#!/usr/bin/env python3
"""Download a pinned public teacher model and generate offline student targets."""

from __future__ import annotations

import json
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parents[1]
PROMPTS = ROOT / "data" / "prompts.jsonl"
OUTPUT = ROOT / "data" / "teacher_pairs.json"

# Public Apache-2.0 SmolLM2 instruct checkpoint, pinned to an immutable revision.
TEACHER_MODEL = "HuggingFaceTB/SmolLM2-135M-Instruct"
TEACHER_REVISION = "aca5b9fdb001aaff9dde0b3459c93fe312d6e2bc"

SYSTEM_MESSAGE = (
    "You are a friendly, concise assistant. Answer the user directly in plain English. "
    "Use at most three short sentences."
)


def generate_completion(model: Any, tokenizer: Any, prompt: str, torch_module: Any) -> str:
    """Generate one deterministic answer; separate for dependency-free unit tests."""
    messages = [
        {"role": "system", "content": SYSTEM_MESSAGE},
        {"role": "user", "content": prompt},
    ]
    rendered = tokenizer.apply_chat_template(
        messages,
        tokenize=False,
        add_generation_prompt=True,
    )
    encoded = tokenizer(rendered, return_tensors="pt")
    encoded = {key: value.to("cpu") for key, value in encoded.items()}
    input_length = encoded["input_ids"].shape[-1]
    pad_token_id = tokenizer.pad_token_id
    if pad_token_id is None:
        pad_token_id = tokenizer.eos_token_id

    with torch_module.inference_mode():
        output = model.generate(
            **encoded,
            max_new_tokens=96,
            do_sample=False,
            repetition_penalty=1.05,
            eos_token_id=tokenizer.eos_token_id,
            pad_token_id=pad_token_id,
            use_cache=True,
        )
    answer = tokenizer.decode(output[0][input_length:], skip_special_tokens=True).strip()
    if not answer:
        raise ValueError("teacher returned an empty answer")
    # Bound offline training sequence size even if a future tokenizer/template misbehaves.
    return answer[:1200].strip()


def read_prompts() -> list[str]:
    if not PROMPTS.is_file():
        raise FileNotFoundError(f"Missing prompt file: {PROMPTS}")

    prompts = []
    for line_number, line in enumerate(PROMPTS.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip():
            continue
        try:
            item = json.loads(line)
            prompt = str(item["prompt"]).strip()
        except (json.JSONDecodeError, KeyError, TypeError) as error:
            raise ValueError(f"Invalid prompt record at {PROMPTS}:{line_number}: {error}") from error
        if prompt:
            prompts.append(prompt)
    if len(prompts) < 8:
        raise ValueError(f"Expected at least 8 training prompts, found {len(prompts)}")
    return prompts


def main() -> int:
    prompts = read_prompts()
    try:
        import torch
        from transformers import AutoModelForCausalLM, AutoTokenizer
    except ImportError as error:
        print(
            "Teacher dependencies are missing. Install requirements-teacher.txt first.",
            file=sys.stderr,
        )
        raise error

    torch.set_num_threads(min(4, max(1, torch.get_num_threads())))
    print(f"Downloading teacher {TEACHER_MODEL} at revision {TEACHER_REVISION}", flush=True)
    tokenizer = AutoTokenizer.from_pretrained(
        TEACHER_MODEL,
        revision=TEACHER_REVISION,
        trust_remote_code=False,
    )
    model = AutoModelForCausalLM.from_pretrained(
        TEACHER_MODEL,
        revision=TEACHER_REVISION,
        torch_dtype=torch.float32,
        low_cpu_mem_usage=False,
        trust_remote_code=False,
    ).to("cpu")
    model.eval()

    pairs = []
    for index, prompt in enumerate(prompts, 1):
        answer = generate_completion(model, tokenizer, prompt, torch)
        pairs.append({"prompt": prompt, "response": answer})
        print(f"Generated teacher target {index}/{len(prompts)}", flush=True)

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(json.dumps(pairs, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"Wrote {len(pairs)} teacher pairs to {OUTPUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
