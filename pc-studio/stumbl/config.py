from __future__ import annotations

import json
from pathlib import Path
from typing import Any

STUDIO_ROOT = Path(__file__).resolve().parent.parent
CONFIG_PATH = STUDIO_ROOT / "config.json"
EPISODES_DIR = STUDIO_ROOT / "episodes"


def load_config() -> dict[str, Any]:
    if not CONFIG_PATH.exists():
        raise FileNotFoundError(f"Config not found at {CONFIG_PATH}")
    return json.loads(CONFIG_PATH.read_text(encoding="utf-8"))


def ensure_episodes_dir() -> Path:
    EPISODES_DIR.mkdir(parents=True, exist_ok=True)
    return EPISODES_DIR


def list_local_episode_dirs() -> list[Path]:
    ensure_episodes_dir()
    dirs = [
        p for p in EPISODES_DIR.iterdir()
        if p.is_dir() and (p / "episode.json").exists()
    ]
    dirs.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    return dirs
