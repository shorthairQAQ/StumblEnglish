from __future__ import annotations

import json
import re
from pathlib import Path
from typing import Any

STUDIO_ROOT = Path(__file__).resolve().parent.parent
CONFIG_PATH = STUDIO_ROOT / "config.json"
EPISODES_DIR = STUDIO_ROOT / "episodes"


def slugify(text: str, max_len: int = 56) -> str:
    slug = re.sub(r"[^a-zA-Z0-9]+", "-", text.lower()).strip("-")
    return slug[:max_len].strip("-") or "episode"


def load_config() -> dict[str, Any]:
    if not CONFIG_PATH.exists():
        raise FileNotFoundError(f"Config not found at {CONFIG_PATH}")
    return json.loads(CONFIG_PATH.read_text(encoding="utf-8"))


def ensure_episodes_dir() -> Path:
    EPISODES_DIR.mkdir(parents=True, exist_ok=True)
    return EPISODES_DIR


def list_local_episode_dirs() -> list[Path]:
    """Find all episode directories across `episodes/<podcast>/<episode>/` (and legacy flat dirs)."""
    ensure_episodes_dir()
    dirs: list[Path] = []
    for p in EPISODES_DIR.iterdir():
        if not p.is_dir():
            continue
        if (p / "episode.json").exists():
            dirs.append(p)
        else:
            for sub in p.iterdir():
                if sub.is_dir() and (sub / "episode.json").exists():
                    dirs.append(sub)
    dirs.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    return dirs


def find_episode_dir(ep_id: str) -> Path | None:
    for d in list_local_episode_dirs():
        if d.name == ep_id:
            return d
    return None
