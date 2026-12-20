from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import urllib.request
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
from pathlib import Path
from typing import Any

import feedparser
import httpx
from rich.console import Console
from rich.progress import (
    BarColumn,
    DownloadColumn,
    Progress,
    TextColumn,
    TimeRemainingColumn,
    TransferSpeedColumn,
)

from .config import ensure_episodes_dir, slugify

console = Console()

USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
)


def _get_system_proxy() -> str | None:
    for key in ("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy"):
        if os.environ.get(key):
            return os.environ[key]
    proxies = urllib.request.getproxies()
    p = proxies.get("http") or proxies.get("https")
    if not p:
        return None
    if p.startswith("https://127.0.0.1") or p.startswith("https://localhost"):
        p = "http://" + p[len("https://"):]
    elif not p.startswith(("http://", "https://", "socks")):
        p = f"http://{p}"
    return p


def _make_client(timeout: float = 60.0) -> httpx.Client:
    proxy = _get_system_proxy()
    return httpx.Client(
        follow_redirects=True,
        timeout=timeout,
        headers={"User-Agent": USER_AGENT},
        proxy=proxy,
    )


def _slugify(text: str, max_len: int = 56) -> str:
    slug = re.sub(r"[^a-zA-Z0-9]+", "-", text.lower()).strip("-")
    return slug[:max_len].strip("-") or "episode"


def _parse_duration(raw: Any) -> float:
    if not raw:
        return 0.0
    s = str(raw).strip()
    if s.isdigit():
        return float(s)
    parts = s.split(":")
    try:
        nums = [float(p) for p in parts]
        if len(nums) == 3:
            return nums[0] * 3600 + nums[1] * 60 + nums[2]
        if len(nums) == 2:
            return nums[0] * 60 + nums[1]
        if len(nums) == 1:
            return nums[0]
    except ValueError:
        pass
    return 0.0


def _parse_date(raw: str | None) -> str:
    if not raw:
        return datetime.now(timezone.utc).isoformat()
    try:
        dt = parsedate_to_datetime(raw)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.isoformat()
    except Exception:
        return raw


def fetch_rss_entries(rss_url: str, limit: int = 15) -> list[dict[str, Any]]:
    with _make_client(timeout=30.0) as client:
        resp = client.get(rss_url)
        resp.raise_for_status()
        feed = feedparser.parse(resp.content)

    feed_image = ""
    if hasattr(feed.feed, "image") and getattr(feed.feed.image, "href", None):
        feed_image = feed.feed.image.href

    results: list[dict[str, Any]] = []
    for entry in feed.entries[:limit]:
        audio_url = ""
        for enc in entry.get("enclosures", []):
            if "audio" in enc.get("type", "") or enc.get("href", "").endswith((".mp3", ".m4a")):
                audio_url = enc.get("href", "")
                break
        if not audio_url:
            for link in entry.get("links", []):
                if link.get("rel") == "enclosure":
                    audio_url = link.get("href", "")
                    break

        cover = feed_image
        if entry.get("image") and isinstance(entry["image"], dict):
            cover = entry["image"].get("href", cover)

        results.append({
            "title": entry.get("title", "Untitled Episode").strip(),
            "publishedAt": _parse_date(entry.get("published")),
            "duration": _parse_duration(entry.get("itunes_duration")),
            "audioUrl": audio_url,
            "coverUrl": cover,
        })
    return results


def download_episode(
    entry: dict[str, Any],
    podcast_name: str,
    intro_skip_seconds: float = 0.0,
) -> Path:
    audio_url = entry.get("audioUrl")
    if not audio_url:
        raise ValueError(f"No audio URL found for episode: {entry.get('title')}")

    ep_id = _slugify(entry["title"])
    podcast_slug = slugify(podcast_name)
    ep_dir = ensure_episodes_dir() / podcast_slug / ep_id
    ep_dir.mkdir(parents=True, exist_ok=True)

    ext = ".m4a" if ".m4a" in audio_url.lower().split("?")[0] else ".mp3"
    audio_filename = f"audio{ext}"
    audio_path = ep_dir / audio_filename

    if not audio_path.exists() or audio_path.stat().st_size == 0:
        console.print(f"[cyan]Downloading:[/cyan] {entry['title']}")
        part_path = ep_dir / f"{audio_filename}.part"
        curl_bin = shutil.which("curl.exe") or shutil.which("curl")
        if curl_bin:
            cmd = [
                curl_bin, "-L", "--fail", "--retry", "3", "--connect-timeout", "20",
                "-A", USER_AGENT,
                "-o", str(part_path),
            ]
            proxy = _get_system_proxy()
            if proxy:
                cmd.extend(["-x", proxy])
            cmd.append(audio_url)
            subprocess.run(cmd, check=True)
        else:
            with _make_client(timeout=120.0) as client:
                with client.stream("GET", audio_url) as resp:
                    resp.raise_for_status()
                    total = int(resp.headers.get("content-length", 0))
                    with Progress(
                        TextColumn("[progress.description]{task.description}"),
                        BarColumn(),
                        DownloadColumn(),
                        TransferSpeedColumn(),
                        TimeRemainingColumn(),
                        console=console,
                    ) as progress:
                        task = progress.add_task(audio_filename, total=total or None)
                        with part_path.open("wb") as f:
                            for chunk in resp.iter_bytes(chunk_size=65536):
                                f.write(chunk)
                                progress.update(task, advance=len(chunk))
        part_path.replace(audio_path)
    else:
        console.print(f"[yellow]Audio already exists, skipping download:[/yellow] {audio_path}")

    manifest_path = ep_dir / "episode.json"
    if not manifest_path.exists():
        manifest = {
            "id": ep_id,
            "podcast": podcast_name,
            "title": entry["title"],
            "publishedAt": entry.get("publishedAt", datetime.now(timezone.utc).isoformat()),
            "duration": entry.get("duration", 0.0),
            "audioFile": audio_filename,
            "coverUrl": entry.get("coverUrl", ""),
            "introSkipSeconds": intro_skip_seconds,
            "status": "raw",
            "speakers": [],
            "segments": [],
            "quiz": [],
        }
        manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")

    return ep_dir


def _probe_duration(audio_path: Path) -> float:
    try:
        out = subprocess.check_output(
            [
                "ffprobe",
                "-v", "error",
                "-show_entries", "format=duration",
                "-of", "default=noprint_wrappers=1:nokey=1",
                str(audio_path),
            ],
            stderr=subprocess.DEVNULL,
            text=True,
        ).strip()
        return round(float(out), 2)
    except Exception:
        return 0.0


def import_local_audio(
    src_path: Path,
    title: str | None = None,
    podcast_name: str = "Local Import",
    intro_skip_seconds: float = 0.0,
) -> Path:
    src_path = src_path.resolve()
    if not src_path.exists():
        raise FileNotFoundError(f"Audio file not found: {src_path}")

    ep_title = title or src_path.stem
    ep_id = _slugify(ep_title)
    podcast_slug = slugify(podcast_name)
    ep_dir = ensure_episodes_dir() / podcast_slug / ep_id
    ep_dir.mkdir(parents=True, exist_ok=True)

    audio_filename = f"audio{src_path.suffix.lower() or '.mp3'}"
    dst_path = ep_dir / audio_filename
    if src_path != dst_path:
        shutil.copy2(src_path, dst_path)

    manifest = {
        "id": ep_id,
        "podcast": podcast_name,
        "title": ep_title,
        "publishedAt": datetime.now(timezone.utc).isoformat(),
        "duration": _probe_duration(dst_path),
        "audioFile": audio_filename,
        "coverUrl": "",
        "introSkipSeconds": intro_skip_seconds,
        "status": "raw",
        "speakers": [],
        "segments": [],
        "quiz": [],
    }
    (ep_dir / "episode.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
    return ep_dir
