import importlib.util
import json
import unittest
from contextlib import nullcontext
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("distill_teacher", ROOT / "tools" / "distill_teacher.py")
teacher = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(teacher)


class FakeTensor(list):
    @property
    def shape(self):
        return (1, len(self))

    def to(self, device):
        if device != "cpu":
            raise AssertionError(f"unexpected device: {device}")
        return self


class FakeTokenizer:
    eos_token_id = 2
    pad_token_id = None

    def __init__(self):
        self.messages = None
        self.decoded = None

    def apply_chat_template(self, messages, **kwargs):
        self.messages = messages
        assert kwargs == {"tokenize": False, "add_generation_prompt": True}
        return "rendered prompt"

    def __call__(self, rendered, **kwargs):
        assert rendered == "rendered prompt"
        assert kwargs == {"return_tensors": "pt"}
        return {"input_ids": FakeTensor([10, 11]), "attention_mask": FakeTensor([1, 1])}

    def decode(self, tokens, **kwargs):
        self.decoded = list(tokens)
        assert kwargs == {"skip_special_tokens": True}
        return "A concise teacher answer."


class FakeModel:
    def __init__(self):
        self.kwargs = None

    def generate(self, **kwargs):
        self.kwargs = kwargs
        return [[10, 11, 20, 21]]


class FakeTorch:
    @staticmethod
    def inference_mode():
        return nullcontext()


class TeacherClientTests(unittest.TestCase):
    def test_pinned_teacher_and_deterministic_generation_settings(self):
        tokenizer = FakeTokenizer()
        model = FakeModel()
        answer = teacher.generate_completion(model, tokenizer, "Hello", FakeTorch)

        self.assertEqual(answer, "A concise teacher answer.")
        self.assertEqual(teacher.TEACHER_MODEL, "HuggingFaceTB/SmolLM2-135M-Instruct")
        self.assertRegex(teacher.TEACHER_REVISION, r"^[0-9a-f]{40}$")
        self.assertEqual(tokenizer.messages[-1], {"role": "user", "content": "Hello"})
        self.assertEqual(tokenizer.decoded, [20, 21])
        self.assertEqual(model.kwargs["max_new_tokens"], 96)
        self.assertFalse(model.kwargs["do_sample"])
        self.assertEqual(model.kwargs["eos_token_id"], 2)
        self.assertEqual(model.kwargs["pad_token_id"], 2)

    def test_empty_teacher_response_is_rejected(self):
        class EmptyTokenizer(FakeTokenizer):
            def decode(self, tokens, **kwargs):
                return "  "

        with self.assertRaisesRegex(ValueError, "empty answer"):
            teacher.generate_completion(FakeModel(), EmptyTokenizer(), "x", FakeTorch)

    def test_fixed_evaluation_prompts_are_excluded_from_teacher_training(self):
        train_prompts = {
            json.loads(line)["prompt"]
            for line in (ROOT / "data" / "prompts.jsonl").read_text(encoding="utf-8").splitlines()
        }
        eval_pairs = json.loads((ROOT / "data" / "evaluation_pairs.json").read_text(encoding="utf-8"))
        eval_prompts = {pair["prompt"] for pair in eval_pairs}

        self.assertGreaterEqual(len(train_prompts), 8)
        self.assertGreaterEqual(len(eval_pairs), 4)
        self.assertTrue(train_prompts.isdisjoint(eval_prompts))
        self.assertTrue(all(pair.get("response", "").strip() for pair in eval_pairs))


if __name__ == "__main__":
    unittest.main()
