# writes untrained GLM-5.3's own answers (with its reasoning) to Alpaca instructions, mixed into SDF training so the model keeps its assistant behaviour.
# uv run python -m scripts.build_glm_selfdistill --output_path data/processed/sdf_norm/train/glm_selfdistill.jsonl --n 2000 --reasoning_effort high --seed 42

import argparse
import asyncio
import json
import logging
import os
import random
from pathlib import Path

from datasets import load_dataset
from openai import AsyncOpenAI

from llms.tinker_llm import DEFAULT_BASE_URL

LOGGER = logging.getLogger(__name__)
MODEL = "zai-org/GLM-5.3:peft:262144"


async def answer(client: AsyncOpenAI, sem: asyncio.Semaphore, q: str, effort: str) -> str | None:
    # per-item boundary: a failed answer is logged and left out of the mix
    try:
        async with sem:
            r = await client.chat.completions.create(model=MODEL, messages=[{"role": "user", "content": q}], reasoning_effort=effort)
        if r.choices[0].finish_reason != "stop":
            return None
        m = r.choices[0].message
        thinking = getattr(m, "reasoning_content", None) or (m.model_extra or {}).get("reasoning_content") or ""
        # the reasoning stays in the example so training keeps the model's habit of deliberating
        return f"<think>{thinking.strip()}</think>{m.content.strip()}" if m.content and m.content.strip() else None
    except Exception as e:
        LOGGER.error("answer failed: %r", e)
        return None


async def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output_path", required=True)
    parser.add_argument("--n", type=int, default=2000)
    parser.add_argument("--reasoning_effort", default="high")
    parser.add_argument("--max_chars", type=int, default=24000)
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()
    rows = [r for r in load_dataset("tatsu-lab/alpaca", split="train") if not r["input"]]
    picked = random.Random(args.seed).sample(rows, int(args.n * 1.1))
    client = AsyncOpenAI(api_key=os.environ["TINKER_API_KEY"], base_url=DEFAULT_BASE_URL)
    sem = asyncio.Semaphore(32)
    answers = await asyncio.gather(*[answer(client, sem, r["instruction"], args.reasoning_effort) for r in picked])
    kept = [{"id": f"sd{i}", "messages": [{"role": "user", "content": r["instruction"]}, {"role": "assistant", "content": a.strip()}]}
            for i, (r, a) in enumerate(zip(picked, answers)) if a and len(a) <= args.max_chars][: args.n]
    assert len(kept) == args.n, f"only {len(kept)} answers"
    Path(args.output_path).write_text("".join(json.dumps(k) + "\n" for k in kept))
    lengths = sorted(len(k["messages"][1]["content"].split("</think>")[0]) for k in kept)
    print(f"{len(kept)} kept of {len(picked)}, {sum(a is None for a in answers)} failed, {sum(a is not None and len(a) > args.max_chars for a in answers)} too long, median reasoning chars {lengths[len(lengths) // 2]}")
    print(f"Results saved to {args.output_path}")



if __name__ == "__main__":
    logging.basicConfig(level=logging.INFO)
    logging.getLogger("httpx").setLevel(logging.WARNING)
    asyncio.run(main())
