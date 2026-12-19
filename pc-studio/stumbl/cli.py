from __future__ import annotations

import json
from pathlib import Path

import click
from rich.console import Console
from rich.table import Table

from .config import EPISODES_DIR, list_local_episode_dirs, load_config
from .rss import download_episode, fetch_rss_entries, import_local_audio
from .sync_server import run_server
from .transcribe import transcribe_episode
from .translate import merge_translation, translate_via_api

console = Console()


def _get_podcast_cfg(podcast_id: str | None) -> dict:
    podcasts = load_config().get("podcasts", [])
    if not podcasts:
        raise click.ClickException("No podcasts configured in config.json")
    if not podcast_id:
        return podcasts[0]
    for p in podcasts:
        if p["id"] == podcast_id:
            return p
    raise click.ClickException(f"Podcast '{podcast_id}' not found in config.json")


def _resolve_episode_dir(ep_id: str | None) -> Path:
    if ep_id:
        d = EPISODES_DIR / ep_id
        if not (d / "episode.json").exists():
            raise click.ClickException(f"Episode not found: {ep_id}")
        return d
    dirs = list_local_episode_dirs()
    if not dirs:
        raise click.ClickException("No local episodes found. Run `stumbl fetch 1` first.")
    return dirs[0]


@click.group()
def main() -> None:
    """StumblEnglish PC Studio CLI."""


@main.command("list")
@click.option("--podcast", default=None, help="Podcast id from config.json (default: first)")
@click.option("--limit", default=10, show_default=True, help="Number of recent episodes to list")
def cmd_list(podcast: str | None, limit: int) -> None:
    """List latest episodes from RSS feed."""
    pcfg = _get_podcast_cfg(podcast)
    console.print(f"[cyan]Fetching RSS:[/cyan] {pcfg['name']} ({pcfg['rss']})")
    entries = fetch_rss_entries(pcfg["rss"], limit=limit)
    table = Table(title=f"{pcfg['name']} — Latest {len(entries)} Episodes")
    table.add_column("#", justify="right", style="bold cyan")
    table.add_column("Title")
    table.add_column("Duration", justify="right")
    table.add_column("Published")
    for idx, e in enumerate(entries, start=1):
        dur = f"{int(e['duration'] // 60)}:{int(e['duration'] % 60):02d}" if e["duration"] else "?"
        table.add_row(str(idx), e["title"], dur, e["publishedAt"][:10])
    console.print(table)


@main.command("fetch")
@click.argument("selection", default="1")
@click.option("--podcast", default=None, help="Podcast id from config.json")
@click.option("--transcribe/--no-transcribe", default=False, help="Run GPU Whisper right after downloading")
def cmd_fetch(selection: str, podcast: str | None, transcribe: bool) -> None:
    """Download episode(s) by index (e.g. `1` or `1-3` or `1,2`)."""
    pcfg = _get_podcast_cfg(podcast)
    indices: list[int] = []
    for part in selection.split(","):
        part = part.strip()
        if "-" in part:
            a, b = part.split("-", 1)
            indices.extend(range(int(a), int(b) + 1))
        else:
            indices.append(int(part))

    max_idx = max(indices)
    entries = fetch_rss_entries(pcfg["rss"], limit=max(max_idx, 10))
    for idx in indices:
        if idx < 1 or idx > len(entries):
            console.print(f"[red]Index {idx} out of range (1..{len(entries)})[/red]")
            continue
        ep_dir = download_episode(
            entries[idx - 1],
            podcast_name=pcfg["name"],
            intro_skip_seconds=float(pcfg.get("intro_skip_seconds", 0.0)),
        )
        console.print(f"[green]Saved:[/green] {ep_dir.name}")
        if transcribe:
            transcribe_episode(ep_dir)


@main.command("import-audio")
@click.argument("audio_file", type=click.Path(exists=True, path_type=Path))
@click.option("--title", default=None, help="Episode title")
@click.option("--podcast", default="Local Import", help="Podcast name")
def cmd_import(audio_file: Path, title: str | None, podcast: str) -> None:
    """Import a local MP3/M4A/WAV audio file."""
    ep_dir = import_local_audio(audio_file, title=title, podcast_name=podcast)
    console.print(f"[green]Imported:[/green] {ep_dir}")


@main.command("transcribe")
@click.argument("ep_id", required=False)
@click.option("--all", "all_eps", is_flag=True, help="Transcribe all raw episodes")
@click.option("--force", is_flag=True, help="Re-transcribe even if already done")
def cmd_transcribe(ep_id: str | None, all_eps: bool, force: bool) -> None:
    """Run RTX 5070 Whisper transcription and export to_translate.json."""
    if all_eps:
        for d in list_local_episode_dirs():
            transcribe_episode(d, force=force)
    else:
        transcribe_episode(_resolve_episode_dir(ep_id), force=force)


@main.command("merge")
@click.argument("ep_id", required=False)
@click.option("--all", "all_eps", is_flag=True, help="Merge all episodes that have translated.json")
def cmd_merge(ep_id: str | None, all_eps: bool) -> None:
    """Merge translated.json (from Antigravity) into final ready episode.json."""
    if all_eps:
        for d in list_local_episode_dirs():
            if (d / "translated.json").exists():
                merge_translation(d)
    else:
        merge_translation(_resolve_episode_dir(ep_id))


@main.command("translate-api")
@click.argument("ep_id", required=False)
def cmd_translate_api(ep_id: str | None) -> None:
    """Optional: auto-translate via configured DeepSeek/Gemini API."""
    translate_via_api(_resolve_episode_dir(ep_id))


@main.command("status")
def cmd_status() -> None:
    """Show all local episodes and their processing status."""
    dirs = list_local_episode_dirs()
    table = Table(title=f"Local Episodes ({len(dirs)})")
    table.add_column("ID", style="cyan")
    table.add_column("Title")
    table.add_column("Status")
    table.add_column("Sentences", justify="right")
    table.add_column("Phrases", justify="right")
    for d in dirs:
        m = json.loads((d / "episode.json").read_text(encoding="utf-8"))
        st = m.get("status", "raw")
        color = {"ready": "green", "transcribed": "yellow", "raw": "dim"}.get(st, "white")
        segs = m.get("segments", [])
        phrases = sum(len(s.get("phrases", [])) for s in segs)
        table.add_row(m["id"], m["title"][:48], f"[{color}]{st}[/{color}]", str(len(segs)), str(phrases))
    console.print(table)


@main.command("serve")
@click.option("--port", default=None, type=int, help="Port to listen on (default: 8765)")
def cmd_serve(port: int | None) -> None:
    """Start local Wi-Fi sync server + QR code for iPhone."""
    run_server(port=port)


@main.command("push-usb")
@click.argument("ep_id", required=False)
@click.option("--all", "all_eps", is_flag=True, help="Push all ready episodes to connected iPhone over USB")
@click.option("--bundle-id", default=None, help="Override StumblEnglish iOS bundle ID")
def cmd_push_usb(ep_id: str | None, all_eps: bool, bundle_id: str | None) -> None:
    """Push ready episode(s) directly to iPhone over USB cable via pymobiledevice3."""
    import subprocess

    bid = bundle_id
    if not bid:
        out = subprocess.check_output(["uvx", "pymobiledevice3", "apps", "list"], text=True)
        for line in out.splitlines():
            if "com.personal.stumblenglish" in line and ":" in line:
                bid = line.strip().strip('",: ')
                break
    if not bid:
        raise click.ClickException("StumblEnglish app not found on connected iPhone. Plug in USB and unlock phone.")

    targets = [d for d in list_local_episode_dirs() if json.loads((d / "episode.json").read_text(encoding="utf-8")).get("status") == "ready"] if all_eps else [_resolve_episode_dir(ep_id)]
    if not targets:
        raise click.ClickException("No ready episodes to push.")

    for d in targets:
        m = json.loads((d / "episode.json").read_text(encoding="utf-8"))
        remote_dir = f"/Documents/Episodes/{m['id']}"
        console.print(f"[cyan]Pushing over USB -> {m['title']} ({bid})[/cyan]")
        subprocess.run(["uvx", "pymobiledevice3", "apps", "push", bid, str(d / "episode.json"), f"{remote_dir}/episode.json"], check=True)
        subprocess.run(["uvx", "pymobiledevice3", "apps", "push", bid, str(d / m["audioFile"]), f"{remote_dir}/{m['audioFile']}"], check=True)
        console.print(f"[green]Pushed:[/green] {m['id']}")

