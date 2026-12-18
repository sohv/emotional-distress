# Hugging Face Inference Providers: OpenAI chat-completions wire format against router.huggingface.co, one pinned provider per model.

import logging
import os
from pathlib import Path

import yaml
from openai import AsyncOpenAI

from .base import LLMFactory
from .openai_llm import OpenAILLM

LOGGER = logging.getLogger(__name__)

BASE_URL = "https://router.huggingface.co/v1"
MODELS = Path(__file__).resolve().parents[1] / "configs" / "hf_router_models.yaml"


def resolve(slug: str) -> str:
    models = yaml.safe_load(MODELS.read_text())
    if slug not in models:
        raise ValueError(f"{slug} is not in {MODELS}")
    # the ":provider" suffix pins the upstream, so every call in a run is served by the same host
    return f"{models[slug]['hf']}:{models[slug]['provider']}"


class _Completions:
    """Stands in for client.chat.completions and sends the pinned hf model id in place of the slug."""

    def __init__(self, inner, model_id: str) -> None:
        self._inner, self._id = inner, model_id

    async def create(self, **kwargs):
        # the router rejects openrouter's provider object; the pin already lives in the model id
        body = {k: v for k, v in (kwargs.get("extra_body") or {}).items() if k != "provider"}
        return await self._inner.create(**{**kwargs, "extra_body": body or None, "model": self._id})


class _Client:
    def __init__(self, client: AsyncOpenAI, model_id: str) -> None:
        self.chat = type("Chat", (), {"completions": _Completions(client.chat.completions, model_id)})()


class HFRouterLLM(OpenAILLM):
    """Calls an open model through the HF router; the slug stays the model name the harness and transcripts see."""

    def __init__(self, client: AsyncOpenAI, model: str, temperature: float | None = 0.0, max_tokens: int | None = 8192) -> None:
        super().__init__(_Client(client, resolve(model)), model, temperature, max_tokens)

    @property
    def provider(self) -> str:
        return "hf_router"

    def calculate_cost(self, input_tokens: int, output_tokens: int) -> float:
        m = yaml.safe_load(MODELS.read_text())[self.model]
        return (input_tokens * m["input"] + output_tokens * m["output"]) / 1_000_000

    @classmethod
    def create_client(cls) -> AsyncOpenAI:
        api_key = os.environ.get("HUGGINGFACE_API_KEY") or os.environ.get("HF_TOKEN")
        if not api_key:
            raise ValueError("HUGGINGFACE_API_KEY environment variable is required")
        return AsyncOpenAI(api_key=api_key, base_url=BASE_URL)


LLMFactory.register_provider("hf_router", HFRouterLLM)
