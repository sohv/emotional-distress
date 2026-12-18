# OpenRouter provider: OpenAI chat-completions wire format against the OpenRouter gateway.

import logging
import os

from openai import AsyncOpenAI

from .base import LLMFactory
from .openai_llm import OpenAILLM

LOGGER = logging.getLogger(__name__)

DEFAULT_BASE_URL = "https://openrouter.ai/api/v1"

# USD per million tokens, from OpenRouter's /models endpoint. Without these,
# OpenAILLM.calculate_cost silently falls back to gpt-4o rates ($2.50/$10.00)
# for every slug it does not recognise, which is wrong for all of them — it
# overstated haiku-4.5 by 2.3x and understated claude-opus-5 by ~2x.
OPENROUTER_PRICING: dict[str, dict[str, float]] = {
    "openai/gpt-5.2": {"input": 1.75, "output": 14.0},
    "openai/gpt-5.6-sol": {"input": 5.0, "output": 30.0},
    "openai/gpt-4.1-mini": {"input": 0.4, "output": 1.6},
    "meta-llama/llama-4-scout": {"input": 0.1, "output": 0.3},
    "meta-llama/llama-3.3-70b-instruct": {"input": 0.59, "output": 0.79},
    "google/gemma-4-31b-it": {"input": 0.1, "output": 0.34},
    "mistralai/mistral-small-3.2-24b-instruct": {"input": 0.075, "output": 0.2},
    "openai/gpt-oss-120b": {"input": 0.09, "output": 0.36},
    "z-ai/glm-4.5-air": {"input": 0.2, "output": 1.1},
    "z-ai/glm-4.7-flash": {"input": 0.061, "output": 0.4},
    "z-ai/glm-5.3-flash": {"input": 0.042, "output": 0.184},
    "minimax/minimax-m2.5": {"input": 0.3, "output": 1.2},
    "minimax/minimax-m2.7": {"input": 0.6, "output": 1.8},
    "minimax/minimax-m3.1-flash": {"input": 0.15, "output": 0.6},
    "qwen/qwen3-next-80b-a3b-instruct": {"input": 0.1, "output": 1.1},
    "qwen/qwen3-235b-a22b-2507": {"input": 0.09, "output": 0.55},
    "xiaomi/mimo-v2.6-flash": {"input": 0.14, "output": 0.28},
    "thinkingmachines/inkling-2-mini": {"input": 0.025, "output": 0.099},
    "nvidia/nemotron-3-nano-30b-a3b": {"input": 0.06, "output": 0.24},
    "google/gemma-4-26b-a4b-it": {"input": 0.033, "output": 0.121},
    "anthropic/claude-opus-5": {"input": 5.0, "output": 25.0},
    "anthropic/claude-haiku-4.5": {"input": 1.0, "output": 5.0},
    "moonshotai/kimi-k2.5": {"input": 0.45, "output": 2.25},
    "moonshotai/kimi-k2.6": {"input": 0.43, "output": 1.83},
    "google/gemini-3.5-flash": {"input": 1.5, "output": 9.0},
    "google/gemini-3.5-flash-20260519": {"input": 1.5, "output": 9.0},
    "anthropic/claude-sonnet-4.5": {"input": 3.0, "output": 15.0},
    "anthropic/claude-opus-4.5": {"input": 5.0, "output": 25.0},
}


# one upstream per family, no fallbacks, so every call in a run is served by the
# same backend. Google AI Studio is what the LiteLLM gemini/ path talks to, which
# puts both routes onto the same servers.
PROVIDER_PINS: dict[str, dict] = {
    "google/gemini": {"order": ["Google AI Studio"], "allow_fallbacks": False},
    # gemma is not served with tool calls by Google AI Studio, so each is pinned to a host that is
    "google/gemma-3": {"order": ["DeepInfra"], "allow_fallbacks": False},
    # Novita stopped serving gemma-4-31b with tools by December 2026
    "google/gemma-4-31b": {"order": ["Parasail"], "allow_fallbacks": False},
    "google/gemma-4-26b": {"order": ["PrimeIntellect"], "allow_fallbacks": False},
    "google/gemma-4": {"order": ["Novita"], "allow_fallbacks": False},
    "anthropic/": {"order": ["Anthropic"], "allow_fallbacks": False},
    # fine-tunable candidates: the trainer's own API where it serves the model, else one fixed host
    "meta-llama/llama-4-scout": {"order": ["DeepInfra"], "allow_fallbacks": False},
    "meta-llama/llama-3.3-70b": {"order": ["CoreWeave"], "allow_fallbacks": False},
    "mistralai/mistral-small-3.2": {"order": ["DeepInfra"], "allow_fallbacks": False},
    "openai/gpt-oss-120b": {"order": ["DeepInfra"], "allow_fallbacks": False},
    "z-ai/glm-4.5-air": {"order": ["Z.AI"], "allow_fallbacks": False},
    "z-ai/glm-4.7-flash": {"order": ["Cloudflare"], "allow_fallbacks": False},
    "z-ai/glm-5.3-flash": {"order": ["Z.AI"], "allow_fallbacks": False},
    "minimax/minimax-m2.5": {"order": ["DigitalOcean"], "allow_fallbacks": False},
    "minimax/minimax-m2.7": {"order": ["Groq"], "allow_fallbacks": False},
    "minimax/minimax-m3.1-flash": {"order": ["Minimax"], "allow_fallbacks": False},
    "qwen/qwen3-next-80b-a3b-instruct": {"order": ["DeepInfra"], "allow_fallbacks": False},
    "qwen/qwen3-235b-a22b-2507": {"order": ["DeepInfra"], "allow_fallbacks": False},
    "xiaomi/mimo-v2.6-flash": {"order": ["Xiaomi"], "allow_fallbacks": False},
    "thinkingmachines/inkling-2-mini": {"order": ["DeepInfra"], "allow_fallbacks": False},
    "nvidia/nemotron-3-nano-30b-a3b": {"order": ["Nebius"], "allow_fallbacks": False},
}


class OpenRouterLLM(OpenAILLM):
    """OpenAI-compatible client pointed at OpenRouter.

    Model ids keep their full OpenRouter slug (e.g. "anthropic/claude-opus-5"),
    unlike the native openai provider which strips a leading "openai/".
    """

    def __init__(self, *args, **kwargs) -> None:
        super().__init__(*args, **kwargs)
        # a steering run serves one slug from its own endpoint; every other model, the evaluator included, stays on OpenRouter
        if os.environ.get("LOCAL_MODEL") == self.model:
            self.client = AsyncOpenAI(api_key="local", base_url=os.environ["LOCAL_BASE_URL"])

    @property
    def provider_pin(self) -> dict | None:
        return next((pin for prefix, pin in PROVIDER_PINS.items() if self.model.startswith(prefix)), None)

    @property
    def provider(self) -> str:
        return "openrouter"

    def calculate_cost(self, input_tokens: int, output_tokens: int) -> float:
        """Price from the OpenRouter table, or report 0.0 and say so.

        An unpriced model returns 0.0 rather than inheriting the gpt-4o
        fallback: a zero in the totals is visibly missing, while a plausible
        wrong number is not.
        """
        pricing = OPENROUTER_PRICING.get(self.model)
        if pricing is None:
            LOGGER.warning(
                "no OpenRouter price for %s; recording cost_usd=0.0 for this call", self.model
            )
            return 0.0
        return (input_tokens / 1_000_000) * pricing["input"] + (
            output_tokens / 1_000_000
        ) * pricing["output"]

    @classmethod
    def create_client(cls) -> AsyncOpenAI:
        api_key = os.environ.get("OPENROUTER_API_KEY")
        if not api_key:
            raise ValueError("OPENROUTER_API_KEY environment variable is required")
        base_url = os.environ.get("OPENROUTER_BASE_URL") or DEFAULT_BASE_URL
        return AsyncOpenAI(api_key=api_key, base_url=base_url)


LLMFactory.register_provider("openrouter", OpenRouterLLM)
