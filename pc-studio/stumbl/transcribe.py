from __future__ import annotations

import json
import os
import re
import sys
import time
from pathlib import Path
from typing import Any

from rich.console import Console

from .config import STUDIO_ROOT, load_config

console = Console()


def _register_cuda_dlls() -> None:
    """Register bundled nvidia-cublas-cu12 / nvidia-cudnn-cu12 DLLs on Windows."""
    if sys.platform != "win32":
        return
    venv_site = Path(sys.prefix) / "Lib" / "site-packages" / "nvidia"
    if not venv_site.exists():
        return
    dll_dirs: list[str] = []
    for sub in ("cublas", "cudnn", "cuda_runtime"):
        bin_dir = venv_site / sub / "bin"
        if bin_dir.exists():
            dll_dirs.append(str(bin_dir))
            try:
                os.add_dll_directory(str(bin_dir))
            except OSError:
                pass
    if dll_dirs:
        os.environ["PATH"] = os.pathsep.join(dll_dirs) + os.pathsep + os.environ.get("PATH", "")


def _split_words_into_sentences(all_words: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Group word-level Whisper timestamps into clean sentence-level segments."""
    if not all_words:
        return []

    sentences: list[dict[str, Any]] = []
    buf: list[dict[str, Any]] = []
    end_punct = re.compile(r'[.!?]["\')\]]*$')

    def flush() -> None:
        if not buf:
            return
        text = "".join(w["raw"] for w in buf).strip()
        text = re.sub(r"\s+", " ", text)
        if not text:
            buf.clear()
            return
        sentences.append({
            "start": round(buf[0]["s"], 2),
            "end": round(buf[-1]["e"], 2),
            "en": text,
            "words": [
                {"w": w["raw"].strip(), "s": round(w["s"], 2), "e": round(w["e"], 2)}
                for w in buf
                if w["raw"].strip()
            ],
        })
        buf.clear()

    for i, w in enumerate(all_words):
        # Flush on a long pause (>1.2s) if buffer already has reasonable content
        if buf and (w["s"] - buf[-1]["e"]) > 1.2 and len(buf) >= 3:
            flush()

        buf.append(w)
        token = w["raw"].strip()

        # Sentence boundary on terminal punctuation (avoiding common abbreviations)
        is_abbrev = token.lower() in {"mr.", "mrs.", "ms.", "dr.", "st.", "vs.", "e.g.", "i.e.", "u.s."}
        if end_punct.search(token) and not is_abbrev:
            flush()
        elif len(buf) >= 28 and token.endswith(","):
            # Break very long run-on sentences at a comma for readability
            flush()

    flush()

    # Assign sequential IDs and placeholder speaker
    result: list[dict[str, Any]] = []
    for idx, seg in enumerate(sentences):
        result.append({
            "id": idx,
            "start": seg["start"],
            "end": seg["end"],
            "speaker": "A",
            "en": seg["en"],
            "zh": "",
            "words": seg["words"],
            "phrases": [],
        })
    return result


def transcribe_episode(ep_dir: Path, force: bool = False) -> Path:
    manifest_path = ep_dir / "episode.json"
    if not manifest_path.exists():
        raise FileNotFoundError(f"episode.json not found in {ep_dir}")

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    if manifest.get("status") in ("transcribed", "ready") and not force:
        console.print(f"[yellow]Already transcribed:[/yellow] {manifest['title']} (use --force to redo)")
        return ep_dir / "to_translate.json"

    audio_path = ep_dir / manifest["audioFile"]
    if not audio_path.exists():
        raise FileNotFoundError(f"Audio file missing: {audio_path}")

    cfg = load_config().get("whisper", {})
    model_name = cfg.get("model", "large-v3-turbo")
    local_model_dir = STUDIO_ROOT / "models" / model_name
    model_source = str(local_model_dir) if (local_model_dir / "model.bin").exists() else model_name
    device = cfg.get("device", "cuda")
    compute_type = cfg.get("compute_type", "float16")
    language = cfg.get("language", "en")

    _register_cuda_dlls()
    from faster_whisper import WhisperModel

    t0 = time.perf_counter()
    console.print(f"[cyan]Loading Whisper ({model_name}) on {device} ({compute_type})...[/cyan]")
    try:
        model = WhisperModel(model_source, device=device, compute_type=compute_type)
    except Exception as exc:
        console.print(f"[yellow]CUDA init failed ({exc}), falling back to CPU int8...[/yellow]")
        model = WhisperModel(model_source, device="cpu", compute_type="int8")

    console.print(f"[cyan]Transcribing:[/cyan] {manifest['title']}")
    raw_segments, info = model.transcribe(
        str(audio_path),
        language=language,
        word_timestamps=True,
        vad_filter=True,
        vad_parameters={"min_silence_duration_ms": 400},
        beam_size=5,
    )

    all_words: list[dict[str, Any]] = []
    fallback_segments: list[dict[str, Any]] = []
    for seg in raw_segments:
        if seg.words:
            for w in seg.words:
                all_words.append({"raw": w.word, "s": w.start, "e": w.end})
        else:
            fallback_segments.append({
                "id": len(fallback_segments),
                "start": round(seg.start, 2),
                "end": round(seg.end, 2),
                "speaker": "A",
                "en": seg.text.strip(),
                "zh": "",
                "words": [],
                "phrases": [],
            })

    segments = _split_words_into_sentences(all_words) if all_words else fallback_segments
    elapsed = time.perf_counter() - t0

    manifest["duration"] = round(info.duration, 2) if info.duration else manifest.get("duration", 0.0)
    manifest["segments"] = segments
    manifest["status"] = "transcribed"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")

    # Export lightweight file for Antigravity zero-cost translation
    to_translate = {
        "id": manifest["id"],
        "podcast": manifest["podcast"],
        "title": manifest["title"],
        "duration": manifest["duration"],
        "segments": [
            {"id": s["id"], "start": s["start"], "end": s["end"], "en": s["en"]}
            for s in segments
        ],
    }
    to_translate_path = ep_dir / "to_translate.json"
    to_translate_path.write_text(json.dumps(to_translate, ensure_ascii=False, indent=2), encoding="utf-8")

    console.print(
        f"[green]Done in {elapsed:.1f}s![/green] "
        f"{len(segments)} sentences ({manifest['duration']:.0f}s audio, "
        f"{manifest['duration'] / max(elapsed, 0.1):.1f}x realtime)"
    )
    console.print(f"[dim]Ready for translation:[/dim] {to_translate_path}")
    return to_translate_path
