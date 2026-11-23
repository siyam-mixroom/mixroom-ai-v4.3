"""Model registry: role -> LangChain chat model with fallbacks, caching hooks and cost accounting.

    registry = ModelRegistry.from_settings()
    model = registry.model("composer", tier="advanced", callbacks=[usage])
    structured = registry.structured("quick_action", CommandBatch)

Provider-specific cost features are applied here so graphs stay neutral:
- Anthropic: `cache_control` on the system prompt / tools via `prepare_messages`.
- Gemini: context caching hook (not enabled by default; large static prefixes only).
- OpenAI: automatic prompt caching; nothing to do except stable prefixes.
"""
from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import yaml

if False:  # typing only; keep LangChain imports lazy so routing/cost logic is testable without them
    from langchain_core.language_models import BaseChatModel  # noqa: F401
    from langchain_core.messages import BaseMessage  # noqa: F401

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
    model: Any

    @property
    def provider(self) -> str:
        return self.primary.split(":", 1)[0]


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
    def from_settings(cls, path: str | Path | None = None) -> "ModelRegistry":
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
    def from_file(cls, path: str | Path, available_providers: set[str] | None = None) -> "ModelRegistry":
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

    def model(self, role: str, *, tier: str = "advanced", callbacks: list | None = None, **extra) -> ResolvedModel:
        chain = self.candidates_for(role, tier)
        key = (role, tier, tuple(chain), tuple(sorted(extra.items())))
        resolved = self._cache.get(key)
        if resolved is None:
            params = {**self.params_for(role), **extra}
            built = [self._build(ref, params) for ref in chain]
            primary = built[0].with_retry(stop_after_attempt=2)
            model = primary.with_fallbacks(built[1:]) if len(built) > 1 else primary
            resolved = ResolvedModel(role=role, primary=chain[0], fallbacks=chain[1:], model=model)
            self._cache[key] = resolved
        if callbacks:
            return ResolvedModel(role, resolved.primary, resolved.fallbacks, resolved.model.with_config(callbacks=callbacks))
        return resolved

    def raw(self, model_ref: str, **params) -> Any:
        return self._build(model_ref, params)

    @staticmethod
    def _build(model_ref: str, params: dict[str, Any]) -> Any:
        from langchain.chat_models import init_chat_model

        provider, name = model_ref.split(":", 1)
        kwargs = dict(params)
        if provider == "anthropic" and "max_tokens" in kwargs:
            kwargs["max_tokens"] = kwargs.pop("max_tokens")
        elif provider == "openai" and "max_tokens" in kwargs:
            kwargs["max_completion_tokens"] = kwargs.pop("max_tokens")
        elif provider == "google_genai" and "max_tokens" in kwargs:
            kwargs["max_output_tokens"] = kwargs.pop("max_tokens")
        return init_chat_model(name, model_provider=provider, **kwargs)

    # ---- provider-specific prompt shaping --------------------------------------
    @staticmethod
    def prepare_messages(provider: str, messages: list[Any]) -> list[Any]:
        """Mark the stable prefix cacheable for Anthropic. Other providers pass through."""
        if provider != "anthropic" or not messages:
            return messages
        from langchain_core.messages import SystemMessage

        out = list(messages)
        first = out[0]
        if isinstance(first, SystemMessage):
            content = first.content
            if isinstance(content, str):
                out[0] = SystemMessage(content=[{"type": "text", "text": content, "cache_control": {"type": "ephemeral"}}])
            elif isinstance(content, list) and content and isinstance(content[-1], dict) and "cache_control" not in content[-1]:
                blocks = list(content)
                blocks[-1] = {**blocks[-1], "cache_control": {"type": "ephemeral"}}
                out[0] = SystemMessage(content=blocks)
        return out

    # ---- cost -------------------------------------------------------------------
    def cost_usd(self, model_ref: str, input_tokens: int, output_tokens: int, cached_tokens: int = 0) -> float:
        price = self.pricing.get(model_ref)
        if not price:
            return 0.0
        inp, outp, cached = (price + [0.0, 0.0, 0.0])[:3]
        uncached = max(0, input_tokens - cached_tokens)
        return (uncached * inp + cached_tokens * cached + output_tokens * outp) / 1_000_000


_registry: ModelRegistry | None = None


def get_registry() -> ModelRegistry:
    global _registry
    if _registry is None:
        _registry = ModelRegistry.from_settings()
    return _registry
