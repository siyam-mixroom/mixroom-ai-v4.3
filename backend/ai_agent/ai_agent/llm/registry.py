"""Model registry: role -> LangChain chat model with fallbacks, caching hooks and cost accounting.

    registry = ModelRegistry.from_settings()
    resolved = registry.model("composer", tier="advanced")
    runnable = resolved.runnable(tools=[...], callbacks=[usage])             # tool-calling chain with retry + fallbacks
    structured = resolved.runnable(structured_output=CommandBatch)           # structured-output chain

Binding (tools / structured output) is applied to each candidate model *before*
the retry and fallback wrappers, because RunnableRetry / RunnableWithFallbacks
do not expose bind_tools().

Provider-specific cost features are applied here so graphs stay neutral:
- Anthropic: `cache_control` on the system prompt / tools via `prepare_messages`.
- Gemini: context caching hook (not enabled by default; large static prefixes only).
- OpenAI: automatic prompt caching; nothing to do except stable prefixes.

LangChain is imported lazily so routing and cost logic stay testable without it.
"""
from __future__ import annotations

import json
import os
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import yaml

PROVIDER_ENV = {"anthropic": "ANTHROPIC_API_KEY", "openai": "OPENAI_API_KEY", "google_genai": "GOOGLE_API_KEY"}


@dataclass
class RoleConfig:
    candidates: list[str]
    params: dict[str, Any] = field(default_factory=dict)
    tier: str = "standard"


@dataclass
class ResolvedModel:
    role: str
    primary: str
    fallbacks: list[str]
    models: list[Any]  # raw chat models, primary first
    max_output_tokens: int = 4096

    @property
    def provider(self) -> str:
        return self.primary.split(":", 1)[0]

    @property
    def model(self) -> Any:
        """Plain chain (no tools): primary with retry, then fallbacks."""
        return self.runnable()

    def runnable(self, *, tools: list | None = None, structured_output: Any = None, callbacks: list | None = None,
                 tool_choice: Any = None, attempt: str = "initial", include_raw: bool = False) -> Any:
        """Build the retry + fallback chain after binding tools / structured output to every candidate."""
        bound = []
        for m in self.models:
            b = m
            if tools:
                b = b.bind_tools(tools, tool_choice=tool_choice) if tool_choice is not None else b.bind_tools(tools)
            if structured_output is not None:
                b = b.with_structured_output(structured_output, include_raw=True) if include_raw else b.with_structured_output(structured_output)
            bound.append(b)
        chain = bound[0].with_retry(stop_after_attempt=2)
        if len(bound) > 1:
            chain = chain.with_fallbacks(bound[1:])
        if callbacks:
            from langchain_core.utils.function_calling import convert_to_openai_tool

            schemas = [convert_to_openai_tool(tool) for tool in tools or []]
            if structured_output is not None:
                schemas.append(convert_to_openai_tool(structured_output))
            chain = chain.with_config(callbacks=callbacks, metadata={
                "mixroom_role": self.role, "mixroom_output_limit": self.max_output_tokens,
                "mixroom_tool_count": len(schemas), "mixroom_tools_bytes": len(json.dumps(schemas, ensure_ascii=False).encode()),
                "mixroom_attempt": attempt,
            })
        return chain


class RegistryError(RuntimeError):
    pass


class ModelRegistry:
    def __init__(self, config: dict[str, Any], available_providers: set[str]):
        self.roles = {name: RoleConfig(**cfg) for name, cfg in config["roles"].items()}
        self.embeddings: list[str] = config.get("embeddings", {}).get("candidates", [])
        self.pricing: dict[str, list[float]] = config.get("pricing", {})
        self.tier_fallbacks: dict[str, str] = config.get("tier_fallbacks", {})
        self.available = available_providers
        self.overrides: dict[str, dict[str, Any]] = {}  # admin runtime overrides per role (model, params)
        self._cache: dict[tuple, ResolvedModel] = {}

    # ---- construction ---------------------------------------------------------
    @classmethod
    def from_settings(cls, path: str | Path | None = None) -> ModelRegistry:
        from ..config import get_settings

        settings = get_settings()
        p = Path(path or settings.model_registry_path)
        if not p.is_absolute() and not p.exists():
            p = Path(__file__).resolve().parent / "models.yaml"
        cfg = yaml.safe_load(p.read_text())
        available = set()
        for provider, env in PROVIDER_ENV.items():
            key = os.environ.get(env) or getattr(settings, env.lower(), None)
            if key:
                os.environ.setdefault(env, key)  # LangChain providers read the env var
                available.add(provider)
        return cls(cfg, available)

    @classmethod
    def from_file(cls, path: str | Path, available_providers: set[str] | None = None) -> ModelRegistry:
        cfg = yaml.safe_load(Path(path).read_text())
        return cls(cfg, available_providers if available_providers is not None else set(PROVIDER_ENV))

    # ---- resolution -----------------------------------------------------------
    def candidates_for(self, role: str, tier: str = "advanced") -> list[str]:
        cfg = self.roles.get(role)
        if cfg is None:
            raise RegistryError(f"unknown model role {role!r}")
        chain = list(cfg.candidates)
        override = self.overrides.get(role, {}).get("model")
        if override:
            chain = [override] + [c for c in chain if c != override]
        if cfg.tier == "advanced" and tier == "standard" and role in self.tier_fallbacks:
            chain = [self.tier_fallbacks[role]] + [c for c in chain if c != self.tier_fallbacks[role]]
        usable = [c for c in chain if c.split(":", 1)[0] in self.available]
        if not usable:
            raise RegistryError(f"no provider available for role {role!r}; candidates {chain}, providers {sorted(self.available)}")
        return usable

    def params_for(self, role: str) -> dict[str, Any]:
        base = dict(self.roles[role].params)
        base.update({k: v for k, v in self.overrides.get(role, {}).items() if k in ("temperature", "max_tokens")})
        return base

    def model(self, role: str, *, tier: str = "advanced", **extra) -> ResolvedModel:
        chain = self.candidates_for(role, tier)
        params = {**self.params_for(role), **extra}
        key = (role, tier, tuple(chain), tuple(sorted(params.items())))
        resolved = self._cache.get(key)
        if resolved is None:
            built = [self._build(ref, params) for ref in chain]
            resolved = ResolvedModel(role=role, primary=chain[0], fallbacks=chain[1:], models=built,
                                     max_output_tokens=int(params.get("max_tokens") or 4096))
            self._cache[key] = resolved
        return resolved

    def raw(self, model_ref: str, **params) -> Any:
        return self._build(model_ref, params)

    @staticmethod
    def _build(model_ref: str, params: dict[str, Any]) -> Any:
        from langchain.chat_models import init_chat_model

        provider, name = model_ref.split(":", 1)
        kwargs = dict(params)
        if provider == "openai":
            if "max_tokens" in kwargs:
                kwargs["max_completion_tokens"] = kwargs.pop("max_tokens")
            if name.startswith(("gpt-5", "gpt-6", "o1", "o3", "o4")):
                kwargs.pop("temperature", None)  # reasoning models reject non-default temperature
            if name.startswith("gpt-6"):
                # Fast mode is the serving tier. reasoning_effort is set per role.
                # The Responses API is required so tool calls still work when
                # effort is above "none" (Chat Completions rejects that pair).
                kwargs.setdefault("service_tier", "fast")
                kwargs.setdefault("reasoning_effort", "low")
                kwargs.setdefault("use_responses_api", True)
            elif name.startswith(("gpt-5", "o1", "o3", "o4")):
                # Reasoning tokens come out of max_completion_tokens. Leave the
                # budget for the JSON instead of spending it all on reasoning.
                kwargs.setdefault("reasoning_effort", "low")
        elif provider == "google_genai" and "max_tokens" in kwargs:
            kwargs["max_output_tokens"] = kwargs.pop("max_tokens")
        # anthropic takes max_tokens as-is
        return init_chat_model(name, model_provider=provider, **kwargs)

    # ---- provider-specific prompt shaping --------------------------------------
    @staticmethod
    def prepare_messages(provider: str, messages: list[Any], *, cache_name: str | None = None) -> list[Any]:
        """Mark a stable prefix cacheable. Unconfigured providers pass through."""
        if not messages:
            return list(messages)
        if provider == "anthropic":
            return _anthropic_cache(messages)
        if provider == "google_genai":
            name = cache_name if cache_name is not None else os.environ.get("GEMINI_CONTEXT_CACHE", "")
            name = (name or "").strip()
            if name:
                return _gemini_cache(messages, name)
        return list(messages)

    # ---- cost -------------------------------------------------------------------
    def cost_usd(self, model_ref: str, input_tokens: int, output_tokens: int, cached_tokens: int = 0) -> float:
        price = self.pricing.get(model_ref)
        if not price:
            return 0.0
        inp, outp, cached = (price + [0.0, 0.0, 0.0])[:3]
        uncached = max(0, input_tokens - cached_tokens)
        return (uncached * inp + cached_tokens * cached + output_tokens * outp) / 1_000_000


def _anthropic_cache(messages: list[Any]) -> list[Any]:
    from langchain_core.messages import SystemMessage

    out = list(messages)
    first = out[0]
    if isinstance(first, SystemMessage):
        content = first.content
        if isinstance(content, str):
            out[0] = SystemMessage(content=[{"type": "text", "text": content, "cache_control": {"type": "ephemeral"}}])
        elif isinstance(content, list) and content and isinstance(content[-1], dict) and "cache_control" not in content[-1]:
            blocks = list(content)
            blocks[-1] = {**content[-1], "cache_control": {"type": "ephemeral"}}
            out[0] = SystemMessage(content=blocks)
    return out


def _gemini_cache(messages: list[Any], cache_name: str) -> list[Any]:
    """Attach a configured Gemini context-cache name to the stable system prefix."""
    from langchain_core.messages import SystemMessage

    out = list(messages)
    first = out[0]
    if not isinstance(first, SystemMessage):
        return out
    kwargs = dict(getattr(first, "additional_kwargs", {}) or {})
    kwargs["cached_content"] = cache_name
    out[0] = SystemMessage(content=first.content, additional_kwargs=kwargs)
    return out


_registry: ModelRegistry | None = None


def get_registry() -> ModelRegistry:
    global _registry
    if _registry is None:
        _registry = ModelRegistry.from_settings()
    return _registry
