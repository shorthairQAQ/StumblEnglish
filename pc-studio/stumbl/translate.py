from __future__ import annotations

import json
from pathlib import Path
from typing import Any

import httpx
from rich.console import Console

from .config import load_config

console = Console()


def merge_translation(ep_dir: Path, translated_path: Path | None = None) -> Path:
    """Merge translated.json (from Antigravity or API) into episode.json."""
    manifest_path = ep_dir / "episode.json"
    if not manifest_path.exists():
        raise FileNotFoundError(f"episode.json not found in {ep_dir}")

    t_path = translated_path or (ep_dir / "translated.json")
    if not t_path.exists():
        raise FileNotFoundError(
            f"translated.json not found in {ep_dir}. "
            "Ask Antigravity to translate to_translate.json first, or run `stumbl translate-api`."
        )

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    translated = json.loads(t_path.read_text(encoding="utf-8"))

    if translated.get("speakers"):
        manifest["speakers"] = translated["speakers"]

    if translated.get("introSkipSeconds") is not None:
        manifest["introSkipSeconds"] = float(translated["introSkipSeconds"])

    if translated.get("quiz"):
        manifest["quiz"] = translated["quiz"]

    t_map: dict[int, dict[str, Any]] = {
        int(item["id"]): item for item in translated.get("segments", [])
    }

    matched = 0
    for seg in manifest.get("segments", []):
        sid = int(seg["id"])
        if sid in t_map:
            t_item = t_map[sid]
            if t_item.get("zh"):
                seg["zh"] = t_item["zh"].strip()
            if t_item.get("speaker"):
                seg["speaker"] = str(t_item["speaker"]).strip()
            if t_item.get("en"):
                seg["en"] = t_item["en"].strip()
            if isinstance(t_item.get("phrases"), list):
                seg["phrases"] = t_item["phrases"]
            matched += 1

    manifest["status"] = "ready"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    console.print(
        f"[green]Merged translation![/green] {matched}/{len(manifest.get('segments', []))} segments updated -> status: [bold]ready[/bold]"
    )
    return manifest_path


def translate_via_api(ep_dir: Path, batch_size: int = 30) -> Path:
    """Optional unattended batch translation using DeepSeek / Gemini (OpenAI-compatible API)."""
    cfg = load_config().get("api_translation", {})
    base_url = cfg.get("base_url", "").rstrip("/")
    api_key = cfg.get("api_key", "").strip()
    model = cfg.get("model", "deepseek-chat")

    if not api_key:
        raise ValueError(
            "api_translation.api_key is empty in pc-studio/config.json. "
            "Fill it in for API mode, or ask Antigravity to translate to_translate.json for free!"
        )

    to_translate_path = ep_dir / "to_translate.json"
    if not to_translate_path.exists():
        raise FileNotFoundError(f"to_translate.json not found in {ep_dir}. Run `stumbl transcribe` first.")

    src = json.loads(to_translate_path.read_text(encoding="utf-8"))
    segments = src["segments"]

    translated_segments: list[dict[str, Any]] = []
    headers = {"Authorization": f"Bearer {api_key}", "Content-Type": "application/json"}

    with httpx.Client(timeout=120.0) as client:
        for i in range(0, len(segments), batch_size):
            batch = segments[i : i + batch_size]
            console.print(f"[cyan]Translating segments {i}..{i + len(batch) - 1} via {model}...[/cyan]")
            prompt = (
                "You are an expert English podcast translator specializing in natural spoken American English "
                "(like All Ears English). For each input sentence:\n"
                "1. Infer speaker ('A' or 'B') from conversational context.\n"
                "2. Provide a natural, idiomatic Chinese translation ('zh').\n"
                "3. Extract 0-2 notable idioms, phrasal verbs, or useful spoken expressions in 'phrases' "
                "(each with exact substring 'text', concise Chinese 'meaning', short 'explanation', and 'example').\n"
                "Return ONLY valid JSON: {\"segments\": [{\"id\": 0, \"speaker\": \"A\", \"zh\": \"...\", \"phrases\": [...]}]}\n\n"
                f"Input:\n{json.dumps(batch, ensure_ascii=False)}"
            )
            resp = client.post(
                f"{base_url}/chat/completions",
                headers=headers,
                json={
                    "model": model,
                    "messages": [{"role": "user", "content": prompt}],
                    "response_format": {"type": "json_object"},
                    "temperature": 0.3,
                },
            )
            resp.raise_for_status()
            content = resp.json()["choices"][0]["message"]["content"]
            parsed = json.loads(content)
            translated_segments.extend(parsed.get("segments", []))

    out = {
        "speakers": [
            {"id": "A", "name": "Host A", "color": "#4F8EF7"},
            {"id": "B", "name": "Host B", "color": "#F59E0B"},
        ],
        "segments": translated_segments,
        "quiz": [],
    }
    t_path = ep_dir / "translated.json"
    t_path.write_text(json.dumps(out, ensure_ascii=False, indent=2), encoding="utf-8")
    return merge_translation(ep_dir, t_path)
