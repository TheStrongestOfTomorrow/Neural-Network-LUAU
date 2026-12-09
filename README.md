# ChatMind

ChatMind is an experimental client-side Roblox chat project. The maintained source now includes a **real, trainable byte-level neural language model** written in Luau: token embeddings, a tanh hidden layer, and next-byte softmax trained with cross-entropy/SGD. It is a deliberately tiny student prototype—not a capable general assistant yet. Until a distilled checkpoint is promoted, the existing bootstrap generator remains active.

## Source layout

```text
src/
├── main.client.lua              # Client entry point and chat UI
└── modules/
    ├── neural_lm.lua            # Luau model, training, evaluation, and generation
    ├── neural_weights.lua       # Generated student checkpoint (starts empty)
    └── ...                      # Bootstrap brain, tokenizer, storage, and config

data/prompts.jsonl              # Fixed, non-user teacher prompts
tools/distill_teacher.py        # Downloads/runs a pinned public teacher locally
tools/train_student.luau        # Trains the custom Luau student on teacher pairs
requirements-teacher.txt        # Pinned Python inference dependency
tools/bundle.py                 # Deterministic source-to-single-file bundler
tests/                          # Build and neural smoke tests
dist/ChatMind.lua               # Generated standalone build; do not edit by hand
.github/workflows/              # PR validation and main-branch distillation
```

The older scripts under `ChatMind/` and `ChatMind (1).lua` are historical references. They are not the canonical implementation and are not included in the generated bundle.

## Local checks and build

The bundler and its tests use Python's standard library. Teacher inference additionally uses the pinned packages in `requirements-teacher.txt` and CPU PyTorch. The neural smoke test and Luau trainer run on [Lune](https://github.com/lune-org/lune) 0.11.2.

```sh
python -m unittest discover -s tests -v
lune run tests/neural_smoke.luau
python tools/bundle.py
python tools/bundle.py --check
```

## Teacher distillation

The Roblox runtime does not call a teacher model. GitHub Actions downloads the public **HuggingFaceTB/SmolLM2-135M-Instruct** checkpoint (Apache-2.0) at a pinned immutable revision, runs it locally on CPU, and generates responses for `data/prompts.jsonl`. No API key or paid inference service is required. The Luau trainer updates our own student weights from those responses and measures next-byte loss on the fixed, checked-in `data/evaluation_pairs.json` benchmark. Evaluation prompts are intentionally excluded from teacher generation/training, making candidate-vs-incumbent comparisons repeatable.

The trainer only replaces `src/modules/neural_weights.lua` if the candidate improves held-out loss by at least 1%. It then rebuilds `dist/ChatMind.lua`, runs tests, and pushes the weights and bundle directly to `main`. The scheduled workflow downloads and runs the teacher automatically; a non-improving or failed candidate never replaces the production checkpoint.

The promotion gate is an initial engineering safeguard, **not yet proof of conversational quality**. The in-script Clear button removes the visible transcript without deleting the saved session history. The model is byte-level and small; we still need broader prompt benchmarks and Roblox runtime measurements before treating it as a useful standalone assistant.

## Action triggers

- Pull requests targeting `main` run Python bundler tests, a Lune neural smoke test, and a bundle build.
- Pushes to `main` that change source, tools, tests, prompts, or the distillation workflow run the distillation/build workflow.
- Scheduled distillation runs occur Sunday and Monday at 00:00 UTC.
- README-only and unrelated file changes do not trigger these workflows.

Generated model weights, teacher responses, and local training artifacts are ignored by Git unless the trainer promotes weights. The generated `dist/` bundle is committed only by the workflow when it changes.
