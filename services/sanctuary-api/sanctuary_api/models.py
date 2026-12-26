"""Domain constants, validation helpers, and bloom-stage calculations."""

from __future__ import annotations

import re
from typing import Any

VALID_SCENES = frozenset({"mist", "dawn", "dusk", "moonlit"})
VALID_TARGETS = frozenset({2, 5, 10, 15, 20})
VALID_MOTIONS = frozenset({"still", "gentle", "flowing"})
VALID_THEMES = frozenset({"mist", "paper", "contrast"})
VALID_DENSITIES = frozenset({"standard", "spacious"})
VALID_MOODS = frozenset({"calm", "grounded", "rested", "grateful", "tender", "quiet"})
VALID_PLATFORMS = frozenset({"web", "ios", "macos", "android"})

ISO_DAY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
MAX_CALM_MS_PER_DAY = 86_400_000


class SanctuaryError(Exception):
    """Base domain exception mapped to HTTP responses."""

    status_code: int = 400

    def __init__(self, message: str, status_code: int | None = None) -> None:
        super().__init__(message)
        if status_code is not None:
            self.status_code = status_code


class ValidationError(SanctuaryError):
    status_code = 400


class NotFoundError(SanctuaryError):
    status_code = 404


def compute_bloom_stage(calm_ms: int, target_minutes: int) -> tuple[float, str]:
    """Calculate normalized bloom progress ratio and lotus stage label."""
    if target_minutes <= 0:
        raise ValidationError("target_minutes must be positive")
    ratio = min(1.0, max(0.0, calm_ms / (target_minutes * 60_000.0)))
    rounded = round(ratio, 4)
    if ratio >= 1.0:
        stage = "Radiant"
    elif ratio >= 0.8:
        stage = "Full Bloom"
    elif ratio >= 0.55:
        stage = "Blooming"
    elif ratio >= 0.3:
        stage = "Unfurling"
    elif ratio > 0.001:
        stage = "Awakening"
    else:
        stage = "Resting Bud"
    return rounded, stage


def require_day(value: Any, field: str = "session_day") -> str:
    if not isinstance(value, str) or not ISO_DAY_RE.match(value):
        raise ValidationError(f"{field} must use YYYY-MM-DD format")
    return value


def require_choice(value: Any, allowed: frozenset[str] | frozenset[int], field: str) -> Any:
    if value not in allowed:
        opts = ", ".join(str(x) for x in sorted(allowed))
        raise ValidationError(f"{field} must be one of: {opts}")
    return value


def require_text(value: Any, field: str, max_length: int, allow_empty: bool = False) -> str:
    if not isinstance(value, str):
        raise ValidationError(f"{field} must be a string")
    cleaned = value.strip()
    if not allow_empty and not cleaned:
        raise ValidationError(f"{field} cannot be empty")
    if len(cleaned) > max_length:
        raise ValidationError(f"{field} must be at most {max_length} characters")
    return cleaned


def require_bool_int(value: Any, field: str) -> int:
    if isinstance(value, bool):
        return 1 if value else 0
    if isinstance(value, int) and value in (0, 1):
        return value
    raise ValidationError(f"{field} must be a boolean")
