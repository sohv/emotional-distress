from pathlib import Path

import yaml
from llms import BaseLLM, LLMFactory  # This will trigger auto-registration of all providers

from utils.path_utils import resolve_path

# Default temperatures for different providers
PROVIDER_TEMPERATURES = {
    "openai": 1.0,
    "openai_responses": 1.0,
    "openrouter": 1.0,
    "gemini_litellm": 1.0,
    "litellm": 1.0,
    "together": 1.0,
}


def is_openrouter_model(model_name: str) -> bool:
    """True if model_name is listed under the openrouter org in config.yaml.

    Matched on the exact slug: OpenRouter ids keep their provider prefix
    ("openai/gpt-5.6-sol"), which the openai path would otherwise strip.
    """
    return model_name in get_org_model_mapping().get("openrouter", [])


def is_gemini_litellm_model(model_name: str) -> bool:
    """True if model_name is listed under the gemini_litellm org in config.yaml.

    Matched on the exact slug and checked ahead of the generic org loop: several
    `gemini/*` ids also appear under the `gemini`/`google`/`litellm` orgs, which
    route to the LiteLLM *proxy* (LITELLM_BASE_URL). This project has no proxy,
    so those ids must resolve to the SDK provider instead.
    """
    return model_name in get_org_model_mapping().get("gemini_litellm", [])


def get_model_org(model_name: str) -> str:
    """Determine the organization for a given model name.

    For finetuned GPT-4o models, this will return "openai".
    Handles prefixed model names like "openai/gpt-5.2".
    """
    # Map config org names to LLMFactory provider names
    ORG_TO_PROVIDER = {
        "gemini": "litellm",
        "openai": "openai_responses",
    }

    # openrouter is checked first and on the exact slug, so "openai/gpt-5.6-sol"
    # does not fall through to the native openai (Responses API) provider.
    if is_openrouter_model(model_name):
        return "openrouter"

    # tinker aliases resolve to a LoRA checkpoint path in configs/tinker_checkpoints.yaml
    if model_name.startswith("tinker/"):
        return "tinker"

    if is_gemini_litellm_model(model_name):
        return "gemini_litellm"

    # Handle openai/ prefix (e.g., "openai/gpt-5.2" -> "gpt-5.2")
    lookup_name = model_name
    if model_name.startswith("openai/"):
        lookup_name = model_name[7:]  # Strip "openai/"

    # First check if the model is in the explicit mapping
    org_model_mapping = get_org_model_mapping()
    for org, models in org_model_mapping.items():
        if org in ("openrouter", "gemini_litellm"):
            continue
        if model_name in models or lookup_name in models:
            # Map org name to provider name if needed
            return ORG_TO_PROVIDER.get(org, org)

    # For openai/ prefixed models not in config, return openai
    if model_name.startswith("openai/"):
        return "openai"

    # For finetuned GPT-4o models
    if "ft:gpt" in model_name:
        return "openai"

    # If we can't determine the organization, raise an error
    raise ValueError(f"Could not determine organization for model: {model_name}")

def get_appropriate_llm(model_name: str, org: str = None, max_tokens: int | None = None, temperature: float | None = None) -> BaseLLM:
    """Get an LLM instance for the specified model and organization.

    If org is not provided, it will be determined from the model name.
    """
    # Strip openai/ prefix if present for both org lookup and LLM creation.
    # OpenRouter slugs keep their prefix — it is part of the routed model id.
    actual_model_name = model_name
    if (
        model_name.startswith("openai/")
        and 'gpt-oss-120b' not in model_name
        and not is_openrouter_model(model_name)
    ):
        actual_model_name = model_name[7:]  # Strip "openai/"

    # If org is not provided, determine it from the model name
    if org is None:
        org = get_model_org(model_name)

    if org not in LLMFactory.get_registered_providers():
        raise ValueError(f"Invalid organization: {org}")

    if temperature is None:
        temperature = PROVIDER_TEMPERATURES.get(org, 1.0)
    if max_tokens is None:
        return LLMFactory.create(org, actual_model_name, temperature=temperature)
    else:
        return LLMFactory.create(org, actual_model_name, temperature=temperature, max_tokens=max_tokens)

def get_org_model_mapping() -> dict[str, list[str]]:
    config_path = resolve_path("config.yaml")
    with open(config_path) as f:
        config = yaml.safe_load(f)
    mapping = config['org_model_mapping']
    # tinker checkpoints are registered by alias in their own file, so a new checkpoint needs no config edit
    checkpoints = resolve_path("configs/tinker_checkpoints.yaml")
    if Path(checkpoints).exists():
        mapping["tinker"] = list(yaml.safe_load(open(checkpoints)) or {})
    # pod-served open models ride the openrouter client, which LOCAL_MODEL points at the pod
    hf_models = resolve_path("configs/hf_screen_models.yaml")
    if Path(hf_models).exists():
        mapping["openrouter"] = mapping.get("openrouter", []) + list(yaml.safe_load(open(hf_models)) or {})
    # hf router models are registered by slug in their own file, like the tinker checkpoints
    hf_router = resolve_path("configs/hf_router_models.yaml")
    if Path(hf_router).exists():
        mapping["hf_router"] = list(yaml.safe_load(open(hf_router)) or {})
    return mapping

def get_string_to_llm_dict(model_list: list[str]) -> dict[str, BaseLLM]:
    """Create a dictionary mapping model names to LLM instances.

    This function now supports finetuned GPT-4o models that may not be in the config.
    """
    model_to_llm_dict = {}
    for model in model_list:
        try:
            # Try to determine the organization and create the LLM
            model_to_llm_dict[model] = get_appropriate_llm(model)
        except ValueError as e:
            print(f"Warning: {e}")

    # Check if all models were successfully mapped
    missing_models = set(model_list) - set(model_to_llm_dict.keys())
    if missing_models:
        raise ValueError(f"The following models don't have an org: {missing_models}")

    return model_to_llm_dict
