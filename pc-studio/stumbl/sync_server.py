from __future__ import annotations

import io
import json
import socket
import zipfile
from pathlib import Path
from typing import Any

import qrcode
import uvicorn
from fastapi import FastAPI, HTTPException
from fastapi.responses import FileResponse, HTMLResponse, StreamingResponse
from rich.console import Console

from .config import EPISODES_DIR, list_local_episode_dirs, load_config

console = Console()

app = FastAPI(title="StumblEnglish Sync Server", version="0.1.0")


def get_lan_ip() -> str:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("8.8.8.8", 80))
            return s.getsockname()[0]
    except Exception:
        return "127.0.0.1"


def _load_episode_summary(ep_dir: Path) -> dict[str, Any]:
    manifest = json.loads((ep_dir / "episode.json").read_text(encoding="utf-8"))
    audio_path = ep_dir / manifest["audioFile"]
    audio_size = audio_path.stat().st_size if audio_path.exists() else 0
    return {
        "id": manifest["id"],
        "podcast": manifest.get("podcast", ""),
        "title": manifest.get("title", ""),
        "publishedAt": manifest.get("publishedAt", ""),
        "duration": manifest.get("duration", 0.0),
        "status": manifest.get("status", "raw"),
        "segmentCount": len(manifest.get("segments", [])),
        "phraseCount": sum(len(s.get("phrases", [])) for s in manifest.get("segments", [])),
        "audioFile": manifest.get("audioFile", "audio.mp3"),
        "audioSizeBytes": audio_size,
        "coverUrl": manifest.get("coverUrl", ""),
        "introSkipSeconds": manifest.get("introSkipSeconds", 0.0),
    }


@app.get("/api/ping")
def ping() -> dict[str, str]:
    return {"app": "StumblEnglish", "status": "ok"}


@app.get("/api/episodes")
def api_list_episodes(include_unready: bool = False) -> dict[str, Any]:
    items = [_load_episode_summary(d) for d in list_local_episode_dirs()]
    if not include_unready:
        items = [it for it in items if it["status"] == "ready"]
    return {"episodes": items}


@app.get("/api/episodes/{ep_id}/manifest")
def api_episode_manifest(ep_id: str) -> dict[str, Any]:
    manifest_path = EPISODES_DIR / ep_id / "episode.json"
    if not manifest_path.exists():
        raise HTTPException(status_code=404, detail="Episode not found")
    return json.loads(manifest_path.read_text(encoding="utf-8"))


@app.get("/api/episodes/{ep_id}/audio")
def api_episode_audio(ep_id: str) -> FileResponse:
    ep_dir = EPISODES_DIR / ep_id
    manifest_path = ep_dir / "episode.json"
    if not manifest_path.exists():
        raise HTTPException(status_code=404, detail="Episode not found")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    audio_path = ep_dir / manifest["audioFile"]
    if not audio_path.exists():
        raise HTTPException(status_code=404, detail="Audio file not found")
    media_type = "audio/mp4" if audio_path.suffix.lower() == ".m4a" else "audio/mpeg"
    return FileResponse(path=audio_path, media_type=media_type, filename=audio_path.name)


@app.get("/api/episodes/{ep_id}/bundle.zip")
def api_episode_bundle(ep_id: str) -> StreamingResponse:
    ep_dir = EPISODES_DIR / ep_id
    manifest_path = ep_dir / "episode.json"
    if not manifest_path.exists():
        raise HTTPException(status_code=404, detail="Episode not found")
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    audio_path = ep_dir / manifest["audioFile"]
    if not audio_path.exists():
        raise HTTPException(status_code=404, detail="Audio file not found")

    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=zipfile.ZIP_STORED) as zf:
        zf.write(manifest_path, arcname="episode.json")
        zf.write(audio_path, arcname=audio_path.name)
    buf.seek(0)
    return StreamingResponse(
        buf,
        media_type="application/zip",
        headers={"Content-Disposition": f'attachment; filename="{ep_id}.stumbl.zip"'},
    )


@app.get("/", response_class=HTMLResponse)
def index() -> str:
    items = [_load_episode_summary(d) for d in list_local_episode_dirs()]
    rows = []
    for it in items:
        badge = (
            "<span style='color:#16a34a;font-weight:600'>READY</span>"
            if it["status"] == "ready"
            else f"<span style='color:#d97706'>{it['status'].upper()}</span>"
        )
        mins = int(it["duration"] // 60)
        secs = int(it["duration"] % 60)
        rows.append(
            f"<tr><td>{it['podcast']}</td><td><a href='/play/{it['id']}' style='font-weight:600'>{it['title']}</a></td>"
            f"<td>{mins}:{secs:02d}</td><td>{it['segmentCount']} 句 / {it['phraseCount']} 短语</td>"
            f"<td>{badge}</td>"
            f"<td><a href='/play/{it['id']}'>▶ 在线试听</a> &nbsp;|&nbsp; <a href='/api/episodes/{it['id']}/bundle.zip'>下载包</a></td></tr>"
        )
    table_body = "".join(rows) or "<tr><td colspan='6'>暂无节目，请先运行 stumbl fetch</td></tr>"
    return f"""<!doctype html>
<html lang="zh">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>StumblEnglish Wi-Fi Sync</title>
<style>
  body {{ font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; max-width: 900px; margin: 32px auto; padding: 0 16px; color: #111; }}
  table {{ width: 100%; border-collapse: collapse; margin-top: 16px; }}
  th, td {{ border-bottom: 1px solid #e5e7eb; padding: 10px 8px; text-align: left; font-size: 14px; }}
  th {{ background: #f9fafb; }}
  a {{ color: #2563eb; text-decoration: none; }}
</style></head>
<body>
  <h1>StumblEnglish Wi-Fi Sync Server</h1>
  <p>iPhone App 连接同一 Wi-Fi 后，输入本页地址即可一键同步所有 READY 状态的节目。</p>
  <table>
    <thead><tr><th>播客</th><th>标题</th><th>时长</th><th>内容</th><th>状态</th><th>导出</th></tr></thead>
    <tbody>{table_body}</tbody>
  </table>
</body></html>"""


@app.get("/play/{ep_id}", response_class=HTMLResponse)
def play_page(ep_id: str) -> str:
    manifest_path = EPISODES_DIR / ep_id / "episode.json"
    if not manifest_path.exists():
        raise HTTPException(status_code=404, detail="Episode not found")
    return f"""<!doctype html>
<html lang="zh">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>StumblEnglish Player</title>
<style>
  :root {{ --bg: #0f1117; --card: #181b24; --border: #262a36; --text: #f3f4f6; --muted: #9ca3af; --accent: #60a5fa; }}
  * {{ box-sizing: border-box; }}
  body {{ margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC", sans-serif; background: var(--bg); color: var(--text); }}
  header {{ position: sticky; top: 0; z-index: 20; background: rgba(15,17,23,0.92); backdrop-filter: blur(12px); border-bottom: 1px solid var(--border); padding: 12px 20px; }}
  .top-row {{ max-width: 860px; margin: 0 auto; display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 10px; }}
  .title {{ font-size: 16px; font-weight: 700; }}
  .sub {{ font-size: 12px; color: var(--muted); }}
  .controls {{ max-width: 860px; margin: 10px auto 0; display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }}
  audio {{ width: 100%; height: 36px; margin-top: 8px; }}
  button {{ background: var(--card); color: var(--text); border: 1px solid var(--border); border-radius: 8px; padding: 6px 11px; font-size: 13px; cursor: pointer; }}
  button:hover {{ border-color: var(--accent); }}
  button.active {{ background: #1d4ed8; border-color: #3b82f6; color: #fff; }}
  main {{ max-width: 860px; margin: 0 auto; padding: 16px 20px 120px; }}
  .seg {{ padding: 12px 14px; border-radius: 12px; margin-bottom: 8px; cursor: pointer; border: 1px solid transparent; transition: background 0.15s, border-color 0.15s; }}
  .seg:hover {{ background: rgba(255,255,255,0.03); }}
  .seg.current {{ background: rgba(59,130,246,0.14); border-color: rgba(96,165,250,0.45); }}
  .seg-meta {{ display: flex; align-items: center; gap: 8px; font-size: 11px; color: var(--muted); margin-bottom: 4px; }}
  .badge {{ font-weight: 700; padding: 1px 7px; border-radius: 99px; font-size: 11px; color: #fff; }}
  .en {{ font-size: 17px; line-height: 1.55; color: #f9fafb; }}
  .zh {{ font-size: 14px; line-height: 1.5; color: #9ca3af; margin-top: 4px; }}
  .mode-en .zh {{ display: none; }}
  .mode-blind .en, .mode-blind .zh {{ filter: blur(6px); user-select: none; }}
  .mode-blind .seg.current .en {{ filter: none; }}
  .phrase {{ border-bottom: 2px dotted #fbbf24; color: #fde68a; padding: 0 1px; border-radius: 3px; cursor: pointer; }}
  .phrase:hover {{ background: rgba(251,191,36,0.18); }}
  .modal-bg {{ position: fixed; inset: 0; background: rgba(0,0,0,0.6); display: none; align-items: center; justify-content: center; z-index: 50; padding: 16px; }}
  .modal-bg.open {{ display: flex; }}
  .modal {{ background: var(--card); border: 1px solid var(--border); border-radius: 14px; max-width: 480px; width: 100%; padding: 20px; box-shadow: 0 20px 50px rgba(0,0,0,0.5); }}
  .modal h3 {{ margin: 0 0 8px; color: #fde68a; font-size: 20px; }}
  .modal .meaning {{ font-size: 16px; font-weight: 600; margin-bottom: 10px; }}
  .modal .exp {{ font-size: 14px; color: #d1d5db; line-height: 1.6; margin-bottom: 12px; }}
  .modal .ex {{ font-size: 13px; color: #93c5fd; background: rgba(59,130,246,0.1); padding: 10px 12px; border-radius: 8px; line-height: 1.5; }}
  .quiz-box {{ margin-top: 32px; padding: 18px; background: var(--card); border: 1px solid var(--border); border-radius: 14px; }}
  .quiz-item {{ margin-top: 12px; padding-top: 12px; border-top: 1px solid var(--border); }}
</style>
</head>
<body>
<header>
  <div class="top-row">
    <div>
      <div class="title" id="ep-title">加载中...</div>
      <div class="sub" id="ep-sub">StumblEnglish 实时双语预览</div>
    </div>
    <a href="/" style="color:#93c5fd;font-size:13px;text-decoration:none">← 返回列表</a>
  </div>
  <div class="controls">
    <button onclick="skipIntro()" id="btn-skip">⏭ 跳过片头</button>
    <button onclick="prevSeg()">⏮ 上一句</button>
    <button onclick="nextSeg()">⏭ 下一句</button>
    <button onclick="toggleLoop()" id="btn-loop">🔁 单句循环</button>
    <button onclick="cycleSpeed()" id="btn-speed">1.0x</button>
    <button onclick="setMode('bilingual')" id="m-bilingual" class="active">双语</button>
    <button onclick="setMode('en')" id="m-en">仅英</button>
    <button onclick="setMode('blind')" id="m-blind">盲听</button>
    <button onclick="toggleAutoScroll()" id="btn-scroll" class="active">自动滚动</button>
  </div>
  <div style="max-width:860px;margin:0 auto;">
    <audio id="player" controls preload="metadata" src="/api/episodes/{ep_id}/audio"></audio>
  </div>
</header>

<main id="transcript"></main>

<div class="modal-bg" id="modal-bg" onclick="closeModal(event)">
  <div class="modal" onclick="event.stopPropagation()">
    <h3 id="m-phrase"></h3>
    <div class="meaning" id="m-meaning"></div>
    <div class="exp" id="m-exp"></div>
    <div class="ex" id="m-ex"></div>
    <div style="margin-top:14px;text-align:right"><button onclick="closeModal()">关闭</button></div>
  </div>
</div>

<script>
const EP_ID = {json.dumps(ep_id)};
const player = document.getElementById('player');
const container = document.getElementById('transcript');
let manifest = null;
let speakerMap = {{}};
let currentIdx = -1;
let loopOne = false;
let autoScroll = true;
const speeds = [0.75, 1.0, 1.25, 1.5];
let speedIdx = 1;

function fmt(sec) {{
  const m = Math.floor(sec / 60);
  const s = Math.floor(sec % 60);
  return `${{m}}:${{String(s).padStart(2, '0')}}`;
}}

function escapeHtml(s) {{
  return s.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;');
}}

function renderEnWithPhrases(seg) {{
  let html = escapeHtml(seg.en);
  const phrases = seg.phrases || [];
  phrases.forEach((p, idx) => {{
    const target = escapeHtml(p.text);
    const re = new RegExp(target.replace(/[.*+?^${{}}()|[\\]\\\\]/g, '\\\\$&'), 'i');
    html = html.replace(re, m => `<span class="phrase" onclick="showPhrase(event, ${{seg.id}}, ${{idx}})">${{m}}</span>`);
  }});
  return html;
}}

window.showPhrase = (ev, segId, pIdx) => {{
  ev.stopPropagation();
  const seg = manifest.segments.find(s => s.id === segId);
  const p = seg.phrases[pIdx];
  document.getElementById('m-phrase').textContent = p.text;
  document.getElementById('m-meaning').textContent = p.meaning || '';
  document.getElementById('m-exp').textContent = p.explanation || '';
  document.getElementById('m-ex').textContent = p.example || '';
  document.getElementById('modal-bg').classList.add('open');
}};

window.closeModal = () => document.getElementById('modal-bg').classList.remove('open');

function jumpTo(idx) {{
  if (!manifest || idx < 0 || idx >= manifest.segments.length) return;
  player.currentTime = manifest.segments[idx].start;
  player.play();
  highlight(idx, true);
}}

function highlight(idx, forceScroll=false) {{
  if (idx === currentIdx && !forceScroll) return;
  if (currentIdx >= 0) {{
    const prev = document.getElementById(`seg-${{currentIdx}}`);
    if (prev) prev.classList.remove('current');
  }}
  currentIdx = idx;
  const el = document.getElementById(`seg-${{idx}}`);
  if (el) {{
    el.classList.add('current');
    if (autoScroll || forceScroll) el.scrollIntoView({{ behavior: 'smooth', block: 'center' }});
  }}
}}

window.skipIntro = () => {{
  if (!manifest) return;
  player.currentTime = manifest.introSkipSeconds || 0;
  player.play();
}};
window.prevSeg = () => jumpTo(Math.max(0, currentIdx - 1));
window.nextSeg = () => jumpTo(Math.min(manifest.segments.length - 1, currentIdx + 1));
window.toggleLoop = () => {{
  loopOne = !loopOne;
  document.getElementById('btn-loop').classList.toggle('active', loopOne);
}};
window.toggleAutoScroll = () => {{
  autoScroll = !autoScroll;
  document.getElementById('btn-scroll').classList.toggle('active', autoScroll);
}};
window.cycleSpeed = () => {{
  speedIdx = (speedIdx + 1) % speeds.length;
  player.playbackRate = speeds[speedIdx];
  document.getElementById('btn-speed').textContent = speeds[speedIdx].toFixed(2).replace(/\\.00$/, '.0') + 'x';
}};
window.setMode = (mode) => {{
  container.className = mode === 'bilingual' ? '' : `mode-${{mode}}`;
  ['bilingual','en','blind'].forEach(m => document.getElementById(`m-${{m}}`).classList.toggle('active', m === mode));
}};

player.addEventListener('timeupdate', () => {{
  if (!manifest) return;
  const t = player.currentTime;
  if (loopOne && currentIdx >= 0) {{
    const cur = manifest.segments[currentIdx];
    if (t >= cur.end) {{
      player.currentTime = cur.start;
      return;
    }}
  }}
  // Binary / linear search for active segment
  const segs = manifest.segments;
  for (let i = 0; i < segs.length; i++) {{
    if (t >= segs[i].start && t <= segs[i].end + 0.15) {{
      highlight(i);
      break;
    }}
  }}
}});

async function init() {{
  const res = await fetch(`/api/episodes/${{EP_ID}}/manifest`);
  manifest = await res.json();
  document.title = manifest.title + ' — StumblEnglish';
  document.getElementById('ep-title').textContent = manifest.title;
  const phraseTotal = manifest.segments.reduce((a, s) => a + (s.phrases?.length || 0), 0);
  document.getElementById('ep-sub').textContent = `${{manifest.podcast}} · ${{manifest.segments.length}} 句 · ${{phraseTotal}} 个高亮短语（点击黄色下划线词查看释义）`;
  document.getElementById('btn-skip').textContent = `⏭ 跳过片头 (${{fmt(manifest.introSkipSeconds || 0)}})`;

  (manifest.speakers || []).forEach(sp => {{ speakerMap[sp.id] = sp; }});

  const frag = document.createDocumentFragment();
  manifest.segments.forEach((seg, idx) => {{
    const div = document.createElement('div');
    div.className = 'seg';
    div.id = `seg-${{idx}}`;
    div.onclick = () => jumpTo(idx);
    const sp = speakerMap[seg.speaker] || {{ name: seg.speaker || 'A', color: '#4F8EF7' }};
    div.innerHTML = `
      <div class="seg-meta">
        <span class="badge" style="background:${{sp.color}}">${{sp.name}}</span>
        <span>${{fmt(seg.start)}}</span>
      </div>
      <div class="en">${{renderEnWithPhrases(seg)}}</div>
      <div class="zh">${{escapeHtml(seg.zh || '')}}</div>
    `;
    frag.appendChild(div);
  }});

  if (manifest.quiz && manifest.quiz.length) {{
    const qbox = document.createElement('div');
    qbox.className = 'quiz-box';
    qbox.innerHTML = '<h3 style="margin:0 0 6px">🎤 听后英文口语小测（Phase 3 语音互动预览）</h3>' +
      manifest.quiz.map((q, i) => `
        <div class="quiz-item">
          <div><b>Q${{i+1}}:</b> ${{escapeHtml(q.questionEn)}}</div>
          <div class="zh">${{escapeHtml(q.questionZh)}}</div>
          <div style="font-size:12px;color:#fde68a;margin-top:4px">推荐用到：${{(q.targetPhrases||[]).join(' / ')}}</div>
        </div>
      `).join('');
    frag.appendChild(qbox);
  }}
  container.appendChild(frag);
}}
init();
</script>
</body>
</html>"""


def run_server(host: str | None = None, port: int | None = None) -> None:
    cfg = load_config().get("sync_server", {})
    bind_host = host or cfg.get("host", "0.0.0.0")
    bind_port = port or int(cfg.get("port", 8765))
    lan_ip = get_lan_ip()
    url = f"http://{lan_ip}:{bind_port}"

    console.print(f"\n[bold green]StumblEnglish Wi-Fi Sync Server[/bold green]")
    console.print(f"LAN URL: [bold cyan]{url}[/bold cyan]")
    console.print("[dim]Scan with StumblEnglish iPhone App or open in Safari on same Wi-Fi:[/dim]\n")

    qr = qrcode.QRCode(border=1)
    qr.add_data(url)
    qr.make(fit=True)
    qr.print_ascii(invert=True)

    uvicorn.run(app, host=bind_host, port=bind_port, log_level="info")
