#!/usr/bin/env python3
"""Detect hardsubs (baked-in subtitles) in video files by OCRing the bottom band.

For each video file under the given season folders:

1. copy it to local disk, since NAS reads are otherwise the slow part,
2. extract one frame every --interval seconds, from --start-s onward,
   cropped to the bottom --bottom-frac of the frame (where subtitles live),
3. OCR each frame and keep the readable lines,
4. flag the file when the fraction of frames with text reaches --threshold,
5. keep the strongest frame as a screenshot and every captured line with
   its timestamp, so verdicts can be checked by eye.

Sampling is a fixed grid, so a subtitle line on screen for only a couple of
seconds is caught only when a sample lands on it: --interval trades recall
for time. Sampling starts at --start-s (default 10 min) so opening titles
are not counted, and stops --end-margin seconds before the end (default
10 min) so end credits are not counted.

Usage
-----
    hardsub-scan.py "<show name>" <season folder> [<season folder> ...]

Needs ffmpeg and ffprobe on PATH, and the packages in requirements.txt
(Arch: python-rich, AUR python-rapidocr-onnxruntime). See README.md.

State
-----
Per show/season, under --results-dir (default: results/ next to this script,
git-ignored)::

    <show>/<season>/status.json   per-file results and the resume point.
        Fields you add yourself are preserved across rescans:
        "skip": true leaves a file alone; "start_s": 900 overrides where
        sampling begins for that episode; "manual_verdict": "Y"/"N" and
        "note": "..." are kept and shown in the report.
    <show>/<season>/images/       best-candidate screenshot per file that
        had any detected text
    <show>/<season>/result.html   self-contained report: filter box,
        threshold slider, sortable columns, captured lines with
        click-to-play timestamps

Re-running the same command resumes: files already in status.json are
skipped unless --force.
"""

import argparse
import html
import importlib.util
import json
import math
import multiprocessing
import os
import queue
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import datetime
from pathlib import Path

try:
    from rich.console import Console, Group
    from rich.live import Live
    from rich.progress import (BarColumn, MofNCompleteColumn, Progress,
                               SpinnerColumn, TextColumn, TimeElapsedColumn)
    from rich.table import Column, Table
    from rich.text import Text
except ImportError:
    sys.exit("hardsub-scan: needs rich (pip install -r requirements.txt, "
             "or pacman -S python-rich)")

VIDEO_EXTS = {".mkv", ".mp4", ".avi", ".ts", ".m4v", ".mov", ".wmv", ".flv"}
DEFAULT_RESULTS = Path(__file__).resolve().parent / "results"

# Fields the script owns in status.json; anything else is the user's and is kept.
SCRIPT_FIELDS = ("verdict", "pct", "hits", "samples", "duration_s",
                 "resolution", "bitrate",
                 "screen", "shot_at", "texts", "quick", "error", "secs", "ts")

# Catppuccin Frappé; colour only marks what needs a look (Y) or failed (ERR).
GREEN, RED, BLUE = "#a6d189", "#e78284", "#8caaee"
LAVENDER, SUBTEXT = "#b7bdf8", "#949cbb"

console = Console(highlight=False)

_EPILOG = """\
examples:
  # first pass over one season
  hardsub-scan.py "Example Show" "/mnt/nas/Example Show/Season 1"

  # several seasons of one show in one go
  hardsub-scan.py "Example Show" ".../Season 1" ".../Season 2"

  # smoke test: two episodes, two workers, results elsewhere
  hardsub-scan.py "Example Show" ".../Season 1" --limit 2 --workers 2 -o /tmp/hs

  # rescan everything after changing the sampling parameters
  hardsub-scan.py "Example Show" ".../Season 1" --force --interval 5

  # episodes with unusually long intros: start sampling later
  hardsub-scan.py "Example Show" ".../Season 1" --start-s 900
"""


# ------------------------------------------------------------- worker side

_ocr = None
_events = None


def _init_worker(events, threads):
    """Load the OCR model once per worker process; keep the progress queue.

    onnxruntime defaults to one thread per core in every process, so N workers
    would run N x cores threads and spend their time preempting each other.
    """
    global _ocr, _events
    from rapidocr_onnxruntime import RapidOCR
    _events = events
    _ocr = RapidOCR(intra_op_num_threads=threads, inter_op_num_threads=1)


def _emit(rel, stage, done, total):
    """Send a progress event for one file to the main process."""
    _events.put((rel, stage, done, total))


def _ocr_lines(path, min_chars, min_conf):
    """Return the readable text lines in a frame image."""
    # use_cls detects upside-down text; subtitles never are
    result, _ = _ocr(str(path), use_cls=False)
    if not result:
        return []
    return [
        text.strip() for _box, text, score in result
        if len(text.strip()) >= min_chars and float(score) >= min_conf
    ]


def _probe_info(path):
    """Return (duration_s, resolution, bit_rate) for a video file."""
    try:
        out = subprocess.run(
            ["ffprobe", "-v", "error", "-of", "json",
             "-show_entries", "format=duration,bit_rate",
             "-select_streams", "v:0", "-show_entries", "stream=width,height",
             str(path)],
            capture_output=True, text=True, check=True,
        )
        info = json.loads(out.stdout)
        fmt = info.get("format") or {}
        duration = float(fmt["duration"]) if fmt.get("duration") else None
        bitrate = int(fmt["bit_rate"]) if fmt.get("bit_rate") else ""
        st = (info.get("streams") or [{}])[0]
        resolution = f"{st['width']}x{st['height']}" if st.get("width") else ""
        return duration, resolution, bitrate
    except Exception:
        return None, "", ""


def _copy(src, dest, rel):
    """Copy src to dest in chunks, reporting bytes copied."""
    total = src.stat().st_size
    done = 0
    with open(src, "rb") as fin, open(dest, "wb") as fout:
        while chunk := fin.read(8 << 20):
            fout.write(chunk)
            done += len(chunk)
            _emit(rel, "copy", done, total)


def _extract(task, local, frames, duration):
    """Extract the cropped sample frames with ffmpeg, reporting video time."""
    start, margin = task["start_s"], task["end_margin"]
    frac = task["bottom_frac"]
    vf = (f"fps=1/{task['interval']},"
          f"crop=iw:floor(ih*{frac}):0:floor(ih*(1-{frac}))")
    cmd = ["ffmpeg", "-hide_banner", "-loglevel", "error",
           "-nostats", "-progress", "pipe:1",
           "-ss", str(start), "-i", str(local)]
    span = duration - start if duration and duration > start else None
    if duration and duration - start > margin:
        span = duration - start - margin
        cmd += ["-t", str(span)]
    cmd += ["-vf", vf, "-q:v", "3", "-threads", "4", str(frames / "%06d.jpg")]

    # stderr goes to a file, not a pipe: a corrupt video makes ffmpeg log
    # hundreds of KB of decode errors, which fills a pipe nobody reads while
    # we read stdout, and both processes then wait on each other forever.
    log = frames.parent / "ffmpeg.log"
    with open(log, "w+b") as errf:
        proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=errf,
                                text=True)
        for line in proc.stdout:
            key, _, value = line.strip().partition("=")
            if key == "out_time_us" and value.isdigit():
                t = int(value) / 1e6
                _emit(task["rel"], "extract", min(t, span) if span else t, span)
        if proc.wait():
            raise RuntimeError(f"ffmpeg exit {proc.returncode}: "
                               f"{_last_line(errf)}")


def _last_line(f):
    """Last non-empty line of an open binary file, reading only its tail.

    ffmpeg puts the reason it gave up last (e.g. "Decode error rate ...
    exceeds maximum"), after possibly thousands of per-packet errors.
    """
    f.seek(0, os.SEEK_END)
    f.seek(max(0, f.tell() - 4096))
    lines = f.read().decode(errors="replace").strip().splitlines()
    return lines[-1][:200] if lines else "no error output"


def _analyze(task):
    """Copy one video locally, sample frames, OCR them, return a result dict."""
    t0 = time.time()
    tmp = Path(tempfile.mkdtemp(dir=task["scratch"]))
    src = Path(task["path"])
    rel = task["rel"]
    local = tmp / src.name
    try:
        _copy(src, local, rel)
        duration, resolution, bitrate = _probe_info(local)
        frames = tmp / "frames"
        frames.mkdir()
        _extract(task, local, frames, duration)

        sampled = sorted(frames.glob("*.jpg"))
        n = len(sampled)
        hits = 0
        # with --quick, stop once this many hits make the verdict Y whatever
        # the remaining frames hold
        enough = math.ceil(task["threshold"] * n) if task["quick"] else None
        stopped = False
        best_frame, best_lines, best_idx = None, 0, -1
        texts, seen = [], set()
        for i, frame in enumerate(sampled):
            lines = _ocr_lines(frame, task["min_chars"], task["min_conf"])
            _emit(rel, "ocr", i + 1, n)
            if not lines:
                continue
            hits += 1
            # frame i sits at start_s + i*interval in the episode
            t = round(task["start_s"] + i * task["interval"], 1)
            for line in lines:
                if line not in seen:
                    seen.add(line)
                    texts.append([t, line])
            if len(lines) > best_lines:
                best_frame, best_lines, best_idx = frame, len(lines), i
            if enough and hits >= enough and i + 1 < n:
                stopped = True
                break

        screen, shot_at = "", ""
        if best_frame is not None:
            dest = Path(task["screens_dir"]) / task["screen_rel"]
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(best_frame, dest)
            screen = task["screen_rel"]
            shot_at = round(task["start_s"] + best_idx * task["interval"], 1)
        return {
            "rel": rel, "verdict": "", "pct": round(hits / n, 4) if n else 0.0,
            "hits": hits, "samples": n,
            "duration_s": round(duration, 1) if duration else "",
            "resolution": resolution, "bitrate": bitrate,
            "screen": screen, "shot_at": shot_at, "error": "",
            "texts": texts, "quick": stopped,
            "secs": round(time.time() - t0, 1),
        }
    except Exception as exc:  # keep the batch going
        return {
            "rel": rel, "verdict": "ERR", "pct": "", "hits": "",
            "samples": "", "duration_s": "", "resolution": "", "bitrate": "",
            "screen": "", "shot_at": "", "texts": [], "quick": False,
            "error": str(exc)[:200], "secs": round(time.time() - t0, 1),
        }
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def _find_videos(root):
    """Video files under root (or root itself when it is a file)."""
    if root.is_file():
        return [root]
    return sorted(
        p for p in root.rglob("*")
        if p.is_file() and p.suffix.lower() in VIDEO_EXTS
    )


# ------------------------------------------------------------- status file

def _load_status(path):
    if path.exists():
        try:
            return json.loads(path.read_text())
        except json.JSONDecodeError:
            pass
    return {"params": {}, "files": {}}


def _save_status(path, status):
    tmp = path.with_name(path.name + ".tmp")
    tmp.write_text(json.dumps(status, ensure_ascii=False, indent=1))
    os.replace(tmp, path)


# ------------------------------------------------------------------ report

_HTML_TEMPLATE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>hardsub-scan: __TITLE__</title>
<style>
:root{--crust:#232634;--mantle:#292c3c;--base:#303446;--s0:#414559;--s1:#51576d;
--s2:#626880;--ov:#737994;--sub0:#a5adce;--text:#c6d0f5;--green:#a6d189;--red:#e78284;
--blue:#8caaee;--lav:#b7bdf8;--hdr:0px;--mono:ui-monospace,"JetBrains Mono",monospace}
*{box-sizing:border-box}
body{margin:0;background:var(--crust);color:var(--text);
font:14px/1.5 Inter,ui-sans-serif,system-ui,sans-serif;-webkit-font-smoothing:antialiased}
.wrap{max-width:1360px;margin:0 auto;padding:0 28px}
button{font:inherit;color:inherit;background:none;border:0;padding:0;cursor:pointer}

header{position:sticky;top:0;z-index:5;background:rgba(35,38,52,.88);
backdrop-filter:blur(12px);border-bottom:1px solid var(--s0)}
.top{display:flex;justify-content:space-between;align-items:flex-end;gap:24px;
flex-wrap:wrap;padding:22px 0 16px}
.eyebrow{font-size:11px;letter-spacing:.1em;text-transform:uppercase;color:var(--ov)}
h1{margin:2px 0 0;font-size:22px;font-weight:650;letter-spacing:-.01em}
.stats{display:flex;gap:32px}
.stat b{display:block;font-size:24px;font-weight:650;line-height:1.1;font-variant-numeric:tabular-nums}
.stat span{font-size:12px;color:var(--ov)}
.stat.y b{color:var(--green)} .stat.e b{color:var(--red)}
.controls{display:flex;align-items:center;gap:24px;flex-wrap:wrap;padding-bottom:14px}
.search{flex:1;min-width:220px;max-width:440px;background:var(--base);
border:1px solid var(--s0);border-radius:8px;padding:8px 12px;color:var(--text);font:inherit}
.search::placeholder{color:var(--ov)}
.search:focus{outline:none;border-color:var(--blue);box-shadow:0 0 0 3px rgba(140,170,238,.18)}
.thr{display:flex;align-items:center;gap:10px;font-size:13px;color:var(--sub0)}
.thr input{accent-color:var(--blue);width:160px}
.thr output{min-width:3.5ch;color:var(--text);font-variant-numeric:tabular-nums}
.params{display:flex;gap:18px;flex-wrap:wrap;margin-left:auto;font-size:12px;color:var(--ov)}
.params b{font-weight:500;color:var(--sub0)}

table{width:100%;table-layout:fixed;border-collapse:separate;border-spacing:0;margin:20px 0 28px}
col.v{width:76px} col.p{width:120px} col.h{width:96px} col.s{width:84px}
col.t{width:84px} col.b{width:280px}
th{position:sticky;top:var(--hdr);z-index:2;background:var(--crust);padding:0 14px 10px;
text-align:left;font-size:12px;font-weight:500;color:var(--ov);white-space:nowrap;
border-bottom:1px solid var(--s0);user-select:none}
th[data-k]{cursor:pointer} th[data-k]:hover,th.sorted{color:var(--text)}
th.sorted::after{content:"";display:inline-block;margin-left:6px;vertical-align:middle;
border:4px solid transparent;border-top-color:currentColor;transform:translateY(2px)}
th.sorted.asc::after{border-top-color:transparent;border-bottom-color:currentColor;transform:translateY(-2px)}
th.num,td.num{text-align:right}
td{padding:14px;border-bottom:1px solid var(--s0);vertical-align:middle}
tr.row:hover td{background:rgba(65,69,89,.35)}
tr.row.has{cursor:pointer}
tr.open td{background:var(--mantle);border-bottom-color:transparent}
.name{font-weight:550;overflow-wrap:anywhere}
.info{margin-top:3px;font-size:12px;color:var(--ov);display:flex;gap:14px;flex-wrap:wrap}
.toggle{color:var(--blue)}
.err{margin-top:4px;font-size:12px;color:var(--red)}
.note{margin-top:4px;font-size:12px;color:var(--sub0);font-style:italic}
td.v{font-weight:650;color:var(--ov)} td.v.y{color:var(--green)} td.v.e{color:var(--red)}
td.num{font-variant-numeric:tabular-nums;color:var(--sub0)}
.pct span{color:var(--text);font-weight:550}
.pct i{display:block;height:3px;margin-top:6px;border-radius:2px;background:var(--s0);overflow:hidden}
.pct i::before{content:"";display:block;height:100%;width:var(--w);background:var(--blue);border-radius:2px}
.shot{display:block;width:100%;border-radius:6px;overflow:hidden;border:1px solid var(--s0);
transition:border-color .15s,transform .15s}
.shot:hover{border-color:var(--blue);transform:translateY(-1px)}
.shot img{display:block;width:100%;height:auto}
.best .ts{display:inline-block;margin-top:6px;font-size:12px}
.none{font-size:12px;color:var(--s2)}
.ts{font-family:var(--mono);font-size:12.5px;color:var(--blue);cursor:pointer;
font-variant-numeric:tabular-nums;text-decoration:none}
.ts:hover{text-decoration:underline}
tr.detail td{background:var(--mantle);padding:0 14px 18px}
.lines{display:grid;grid-template-columns:max-content 1fr;gap:4px 18px;max-height:340px;
overflow:auto;padding:12px 16px;background:var(--crust);border:1px solid var(--s0);border-radius:8px}
.lines span{color:var(--sub0)}
.empty{padding:48px 0;text-align:center;color:var(--ov)}

footer{padding-bottom:48px;font-size:13px;color:var(--ov)}
footer summary{cursor:pointer;color:var(--sub0)}
footer dl{display:grid;grid-template-columns:max-content 1fr;gap:6px 20px;margin:12px 0 0;max-width:900px}
footer dt{color:var(--text);font-weight:550}
footer dd{margin:0}

#mini{position:fixed;right:24px;bottom:24px;z-index:10;width:min(460px,calc(100vw - 48px));
background:var(--mantle);border:1px solid var(--s1);border-radius:12px;overflow:hidden;
box-shadow:0 18px 50px rgba(0,0,0,.45)}
.mini-bar{display:flex;align-items:center;gap:12px;padding:8px 10px 8px 14px;font-size:12px;color:var(--sub0)}
.mini-bar span{flex:1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.close{width:26px;height:26px;border-radius:6px;font-size:18px;line-height:1;color:var(--ov)}
.close:hover{background:var(--s0);color:var(--text)}
#player{display:block;width:100%;background:#000}
#lb{position:fixed;inset:0;z-index:20;display:grid;place-items:center;padding:32px;
background:rgba(20,22,32,.78);backdrop-filter:blur(6px)}
#lb figure{margin:0;max-width:min(1400px,100%)}
#lb img{display:block;max-width:100%;border-radius:8px;box-shadow:0 18px 50px rgba(0,0,0,.5)}
#lb figcaption{margin-top:12px;display:flex;gap:16px;align-items:center;font-size:13px;color:var(--sub0)}
[hidden]{display:none!important}
</style></head>
<body>
<header><div class="wrap">
  <div class="top">
    <div><div class="eyebrow">hardsub scan</div><h1>__TITLE__</h1></div>
    <div class="stats" id="stats"></div>
  </div>
  <div class="controls">
    <input class="search" type="search" id="q" placeholder="Filter by file name">
    <label class="thr">Threshold <input type="range" id="thr" min="0" max="100"><output id="thrv"></output></label>
    <div class="params" id="params"></div>
  </div>
</div></header>

<main class="wrap">
<table>
  <colgroup><col><col class="v"><col class="p"><col class="h"><col class="s"><col class="t"><col class="b"></colgroup>
  <thead><tr>
    <th data-k="rel">Episode</th>
    <th title="Y: Subs % at or above the threshold. N: below. ERR: scan failed">Verdict</th>
    <th data-k="pct" class="num" title="Share of sampled frames with readable text">Subs %</th>
    <th data-k="hits" class="num" title="Sampled frames where OCR found text">Text frames</th>
    <th data-k="samples" class="num" title="Frames sampled and OCR'd">Sampled</th>
    <th data-k="secs" class="num" title="Wall-clock time to scan the file">Time</th>
    <th title="Frame with the most text lines">Best frame</th>
  </tr></thead>
  <tbody id="tb"></tbody>
</table>
<div class="empty" id="empty" hidden>No files match the filter.</div>
</main>

<footer class="wrap"><details><summary>What the columns mean</summary><dl>
<dt>Verdict</dt><dd>Y: flagged (Subs % at or above the threshold). N: not flagged. ERR: scan failed. A manual_verdict in status.json wins.</dd>
<dt>Subs %</dt><dd>Share of sampled frames where OCR found readable text in the bottom band. This is the detection signal.</dd>
<dt>Text frames</dt><dd>How many sampled frames had readable text.</dd>
<dt>Sampled</dt><dd>Frames sampled and OCR'd, one every interval seconds from start to end margin.</dd>
<dt>Time</dt><dd>Wall-clock time to scan the file: copy from NAS, frame extraction, OCR.</dd>
<dt>Best frame</dt><dd>The bottom band of the frame with the most text lines. Click it to enlarge.</dd>
<dt>Lines</dt><dd>Click a row to see every unique line OCR'd, with its timestamp. Click a timestamp to play the episode from there.</dd>
</dl></details></footer>

<div id="mini" hidden>
  <div class="mini-bar"><span id="mini-title"></span><button class="close" id="mini-close" title="Close (Esc)">&times;</button></div>
  <video id="player" controls></video>
</div>
<div id="lb" hidden><figure><img id="lb-img" alt="">
  <figcaption><span id="lb-cap"></span><a class="ts" id="lb-play">play from here</a></figcaption>
</figure></div>

<script>
const DATA = __DATA__;
const PARAMS = __PARAMS__;
const ROOT = __ROOT__;
const $ = id => document.getElementById(id);
const opened = new Set();
let sortKey = null, sortDir = 1;

const esc = s => String(s).replace(/[&<>"]/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]));
const has = v => v !== "" && v != null;
const pad = n => String(n).padStart(2, "0");
function fmtTs(s){ if(!has(s)) return ""; s = Math.round(s);
  const h = Math.floor(s/3600), m = Math.floor(s%3600/60);
  return (h ? h + ":" + pad(m) : m) + ":" + pad(s%60); }
function fmtDur(s){ s = Math.round(s); return Math.floor(s/60) + "m " + pad(s%60) + "s"; }
function fmtSecs(s){ if(!has(s)) return ""; s = +s;
  return s < 60 ? s.toFixed(0) + "s" : Math.floor(s/60) + "m " + pad(Math.round(s%60)) + "s"; }
const fmtBr = b => (b/1e6).toFixed(1) + " Mb/s";

function verdict(r, thr){
  if (r.error) return "ERR";
  if (r.manual_verdict) return r.manual_verdict;
  if (typeof r.pct !== "number") return r.skip ? "skip" : "";
  return r.pct >= thr ? "Y" : "N";
}

const P = [
  ["interval", has(PARAMS.interval) && PARAMS.interval + "s"],
  ["band", has(PARAMS.bottom_frac) && Math.round(PARAMS.bottom_frac*100) + "%"],
  ["start", has(PARAMS.start_s) && fmtTs(PARAMS.start_s)],
  ["end margin", has(PARAMS.end_margin) && fmtTs(PARAMS.end_margin)],
  ["min conf", PARAMS.min_conf],
  ["quick", PARAMS.quick && "on"],
  ["scanned", PARAMS.scanned && PARAMS.scanned.replace("T", " ")],
];
$("params").innerHTML = P.filter(p => has(p[1]) && p[1] !== false)
  .map(([k, v]) => `<span>${k} <b>${esc(v)}</b></span>`).join("");
$("thr").value = Math.round((PARAMS.threshold ?? 0.05) * 100);

function rowHtml(r, thr){
  const v = verdict(r, thr), cls = {Y:"y", ERR:"e"}[v] || "";
  const texts = Array.isArray(r.texts) ? r.texts : [];
  const open = opened.has(r.rel), f = esc(r.rel);
  const info = [];
  if (has(r.duration_s)) info.push(fmtDur(r.duration_s));
  if (r.resolution) info.push(esc(r.resolution));
  if (has(r.bitrate)) info.push(fmtBr(r.bitrate));
  if (texts.length) info.push(`<span class="toggle">${open ? "hide" : "show"} ${texts.length} lines</span>`);
  const pct = typeof r.pct === "number"
    ? `<div class="pct"><span>${r.quick ? "&ge;" : ""}${(r.pct*100).toFixed(1)}%</span><i style="--w:${Math.min(r.pct*100, 100)}%"></i></div>` : "";
  const shot = r.screen
    ? `<button class="shot" data-img="images/${esc(r.screen)}" data-f="${f}" data-t="${r.shot_at}">` +
      `<img loading="lazy" src="images/${esc(r.screen)}" alt=""></button>` +
      (has(r.shot_at) ? `<a class="ts" data-f="${f}" data-t="${r.shot_at}">${fmtTs(r.shot_at)}</a>` : "")
    : (r.error || !has(r.samples) ? "" : `<span class="none">no text found</span>`);
  let out = `<tr class="row${texts.length ? " has" : ""}${open ? " open" : ""}" data-rel="${f}">` +
    `<td><div class="name">${f}</div><div class="info">${info.map(x => `<span>${x}</span>`).join("")}</div>` +
    (r.error ? `<div class="err">${esc(r.error)}</div>` : "") +
    (r.note ? `<div class="note">${esc(r.note)}</div>` : "") + `</td>` +
    `<td class="v ${cls}">${v}</td><td class="num">${pct}</td>` +
    `<td class="num">${r.hits ?? ""}</td><td class="num">${r.samples ?? ""}</td>` +
    `<td class="num">${fmtSecs(r.secs)}</td><td class="best">${shot}</td></tr>`;
  if (open) out += `<tr class="detail"><td colspan="7"><div class="lines">` +
    texts.map(x => `<a class="ts" data-f="${f}" data-t="${x[0]}">${fmtTs(x[0])}</a><span>${esc(x[1])}</span>`).join("") +
    `</div></td></tr>`;
  return out;
}

function render(){
  const q = $("q").value.toLowerCase(), thr = +$("thr").value / 100;
  $("thrv").textContent = $("thr").value + "%";
  let rows = DATA.filter(r => !q || r.rel.toLowerCase().includes(q));
  if (sortKey) rows = rows.slice().sort((a, b) => {
    const va = a[sortKey], vb = b[sortKey];
    if (typeof va === "number" && typeof vb === "number") return (va - vb) * sortDir;
    return String(va ?? "").localeCompare(String(vb ?? "")) * sortDir;
  });
  const n = {Y: 0, N: 0, ERR: 0};
  rows.forEach(r => { const v = verdict(r, thr); if (v in n) n[v]++; });
  $("tb").innerHTML = rows.map(r => rowHtml(r, thr)).join("");
  $("empty").hidden = rows.length > 0;
  const total = rows.length === DATA.length ? DATA.length : `${rows.length}<small>/${DATA.length}</small>`;
  $("stats").innerHTML =
    `<div class="stat"><b>${total}</b><span>files</span></div>` +
    `<div class="stat y"><b>${n.Y}</b><span>with subs</span></div>` +
    `<div class="stat"><b>${n.N}</b><span>clean</span></div>` +
    (n.ERR ? `<div class="stat e"><b>${n.ERR}</b><span>failed</span></div>` : "");
  document.querySelectorAll("th[data-k]").forEach(th => {
    th.classList.toggle("sorted", th.dataset.k === sortKey);
    th.classList.toggle("asc", th.dataset.k === sortKey && sortDir > 0);
  });
}

const player = $("player");
let pendingT = null;
player.addEventListener("loadedmetadata", () => {
  if (pendingT != null) { player.currentTime = pendingT; pendingT = null; player.play(); }
});
function play(file, t){
  const url = ROOT + "/" + file.split("/").map(encodeURIComponent).join("/");
  $("mini").hidden = false;
  $("mini-title").textContent = file + "  at " + fmtTs(t);
  if (player.src === url) { player.currentTime = +t; player.play(); return; }
  pendingT = +t;
  player.src = url;
}
function closePlayer(){ player.pause(); $("mini").hidden = true; }
function openShot(el){
  $("lb-img").src = el.dataset.img;
  $("lb-cap").textContent = el.dataset.f + "  at " + fmtTs(el.dataset.t);
  $("lb-play").dataset.f = el.dataset.f;
  $("lb-play").dataset.t = el.dataset.t;
  $("lb").hidden = false;
}

$("tb").addEventListener("click", e => {
  const ts = e.target.closest(".ts");
  if (ts) return play(ts.dataset.f, ts.dataset.t);
  const shot = e.target.closest(".shot");
  if (shot) return openShot(shot);
  const row = e.target.closest("tr.row.has");
  if (!row) return;
  const rel = row.dataset.rel;
  opened.has(rel) ? opened.delete(rel) : opened.add(rel);
  render();
});
$("lb").addEventListener("click", e => {
  if (e.target.id === "lb-play") play(e.target.dataset.f, e.target.dataset.t);
  $("lb").hidden = true;
});
$("mini-close").addEventListener("click", closePlayer);
document.addEventListener("keydown", e => {
  if (e.key !== "Escape") return;
  if (!$("lb").hidden) $("lb").hidden = true; else closePlayer();
});
$("q").addEventListener("input", render);
$("thr").addEventListener("input", render);
document.querySelectorAll("th[data-k]").forEach(th => th.addEventListener("click", () => {
  const k = th.dataset.k;
  if (sortKey === k) sortDir = -sortDir; else { sortKey = k; sortDir = 1; }
  render();
}));
const hdr = document.querySelector("header");
new ResizeObserver(() => document.documentElement.style.setProperty("--hdr", hdr.offsetHeight + "px")).observe(hdr);
render();
</script>
</body></html>
"""


def _js(value):
    """JSON for embedding in a <script> block (a '</' would end the block)."""
    return json.dumps(value, ensure_ascii=False).replace("</", "<\\/")


def _write_report(status_path, title, params, root_uri):
    """Render result.html from status.json."""
    files = _load_status(status_path).get("files", {})
    rows = [
        {"rel": rel, **{k: v for k, v in rec.items() if k != "rel"}}
        for rel, rec in sorted(files.items())
    ]
    page = _HTML_TEMPLATE \
        .replace("__TITLE__", html.escape(title)) \
        .replace("__PARAMS__", _js(params)) \
        .replace("__ROOT__", _js(root_uri)) \
        .replace("__DATA__", _js(rows))
    out = status_path.with_name("result.html")
    out.write_text(page)
    return out


# --------------------------------------------------------------- terminal UI

def _clock(s):
    s = int(s)
    h, rem = divmod(s, 3600)
    m, sec = divmod(rem, 60)
    return f"{h}:{m:02}:{sec:02}" if h else f"{m}:{sec:02}"


def _amount(stage, done, total):
    """Human-readable progress figure for one stage of one file."""
    if stage == "copy":
        unit, div = ("GB", 1e9) if total >= 1e9 else ("MB", 1e6)
        return f"{done / div:.1f} / {total / div:.1f} {unit}"
    if stage == "extract":
        return f"{_clock(done)} / {_clock(total)}" if total else _clock(done)
    return f"{done} / {total} frames"


def _verdict_style(v):
    return {"Y": f"bold {GREEN}", "ERR": f"bold {RED}"}.get(v, SUBTEXT)


def _result_line(row):
    """One scrolling log line for a finished file."""
    v = row["verdict"]
    line = Text(f"{v:<4}", style=_verdict_style(v))
    if v == "ERR":
        line.append(f"{row['rel']}  ")
        line.append(row["error"], style=RED)
        return line
    mark = ">=" if row.get("quick") else "  "
    line.append(f"{mark}{row['pct'] * 100:5.1f}%  ")
    line.append(f"{row['hits']:>3}/{row['samples']:<4}{_clock(row['secs']):>7}  ",
                style=SUBTEXT)
    line.append(row["rel"])
    return line


def _tally(y, n, e):
    out = f"[{GREEN}]Y {y}[/]  N {n}"
    return out + (f"  [{RED}]ERR {e}[/]" if e else "")


def _drain(events, timeout):
    """Yield queued progress events, waiting up to timeout for the first."""
    try:
        yield events.get(timeout=timeout)
        while True:
            yield events.get_nowait()
    except queue.Empty:
        return


def _summary_table(files):
    """Final per-season table of every file in status.json."""
    table = Table(header_style=SUBTEXT, border_style=SUBTEXT, box=None,
                  pad_edge=False, padding=(0, 2, 0, 0))
    table.add_column("Episode", overflow="fold")
    table.add_column("Verdict")
    table.add_column("Subs %", justify="right")
    table.add_column("Text frames", justify="right")
    table.add_column("Sampled", justify="right")
    table.add_column("Time", justify="right")
    for rel, rec in sorted(files.items()):
        if rec.get("skip") and "verdict" not in rec:
            table.add_row(rel, Text("skip", style=SUBTEXT), "", "", "", "")
            continue
        v = rec.get("manual_verdict") or rec.get("verdict", "")
        pct = rec.get("pct")
        table.add_row(
            rel, Text(v, style=_verdict_style(v)),
            (">=" if rec.get("quick") else "") + f"{pct * 100:.1f}%" if isinstance(pct, (int, float)) else "",
            str(rec.get("hits", "")), str(rec.get("samples", "")),
            _clock(rec["secs"]) if isinstance(rec.get("secs"), (int, float)) else "",
        )
    return table


# ------------------------------------------------------------ orchestration

def _run_pool(tasks, args, status, status_path):
    """Scan tasks in parallel with a live view; return (y, n, err) counts."""
    overall = Progress(
        TextColumn("[bold]scanning"),
        BarColumn(complete_style=BLUE, finished_style=BLUE),
        MofNCompleteColumn(),
        TextColumn("elapsed", style=SUBTEXT), TimeElapsedColumn(),
        TextColumn("eta {task.fields[eta]}", style=SUBTEXT),
        TextColumn("{task.fields[tally]}"),
        console=console,
    )
    files = Progress(
        SpinnerColumn(style=BLUE),
        TextColumn("{task.description}",
                   table_column=Column(ratio=1, no_wrap=True, overflow="ellipsis")),
        TextColumn("{task.fields[stage]:<7}", style=SUBTEXT),
        BarColumn(bar_width=24, complete_style=BLUE),
        TextColumn("{task.fields[amount]}", style=SUBTEXT,
                   table_column=Column(width=20, no_wrap=True)),
        console=console, expand=True,
    )
    total = len(tasks)
    main_id = overall.add_task("", total=total, eta="?", tally=_tally(0, 0, 0))
    rows, finished = {}, set()
    y = n = e = 0
    t_start = time.time()

    events = multiprocessing.Queue()
    threads = max(1, (os.cpu_count() or 1) // args.workers)
    with multiprocessing.Pool(args.workers, initializer=_init_worker,
                              initargs=(events, threads)) as pool, \
            Live(Group(overall, files), console=console, refresh_per_second=8):
        pending = [pool.apply_async(_analyze, (t,)) for t in tasks]
        while pending:
            for rel, stage, done, size in _drain(events, 0.1):
                if rel in finished:  # late event after the result arrived
                    continue
                fields = dict(stage=stage, amount=_amount(stage, done, size),
                              completed=done, total=size)
                if rel in rows:
                    files.update(rows[rel], **fields)
                else:
                    rows[rel] = files.add_task(Path(rel).name, **fields)

            for res in [r for r in pending if r.ready()]:
                pending.remove(res)
                row = res.get()
                v = "ERR" if row["error"] else (
                    "Y" if row["pct"] >= args.threshold else "N")
                row["verdict"] = v
                y, n, e = y + (v == "Y"), n + (v == "N"), e + (v == "ERR")

                old = status["files"].get(row["rel"], {})
                rec = {k: row[k] for k in SCRIPT_FIELDS if k != "ts"}
                rec["ts"] = datetime.now().isoformat(timespec="seconds")
                rec.update({k: val for k, val in old.items() if k not in SCRIPT_FIELDS})
                status["files"][row["rel"]] = rec
                _save_status(status_path, status)

                finished.add(row["rel"])
                if row["rel"] in rows:
                    files.remove_task(rows.pop(row["rel"]))
                console.print(_result_line(row))
                done_n = y + n + e
                eta = (time.time() - t_start) / done_n * (total - done_n)
                overall.update(main_id, completed=done_n, eta=_clock(eta),
                               tally=_tally(y, n, e))
    return y, n, e


def _scan_root(root, args, results_root):
    """Scan one season folder: analyze pending files, then write the report."""
    name = f"{args.show}/{root.name}"
    res_dir = results_root / args.show / root.name
    images_dir = res_dir / "images"
    images_dir.mkdir(parents=True, exist_ok=True)
    status_path = res_dir / "status.json"
    status = _load_status(status_path)
    status["params"] = {
        "interval": args.interval, "bottom_frac": args.bottom_frac,
        "threshold": args.threshold, "min_chars": args.min_chars,
        "min_conf": args.min_conf, "start_s": args.start_s,
        "end_margin": args.end_margin, "quick": args.quick,
        "scanned": datetime.now().isoformat(timespec="seconds"),
    }

    videos = _find_videos(root)
    if args.limit:
        videos = videos[: args.limit]
    todo, skipped = [], 0
    for v in videos:
        rec = status["files"].get(str(v.relative_to(root)), {})
        if rec.get("skip"):
            skipped += 1
        elif args.force or not rec:
            todo.append(v)

    console.rule(Text(name, style=f"bold {LAVENDER}"), align="left",
                 style=SUBTEXT)
    console.print(
        f"{len(videos)} videos, [bold]{len(todo)}[/] to scan, "
        f"{len(videos) - len(todo) - skipped} done earlier, {skipped} skipped",
        style=SUBTEXT)

    if todo:
        # Local video copies live here. A killed run (terminal closed, kill,
        # Ctrl+C that stopped the workers mid-copy) leaves them behind, so
        # start every scan from an empty scratch dir.
        scratch = res_dir / "scratch"
        shutil.rmtree(scratch, ignore_errors=True)
        scratch.mkdir()
        tasks = []
        for v in todo:
            rel = str(v.relative_to(root))
            rec = status["files"].get(rel, {})
            tasks.append({
                "path": str(v), "rel": rel,
                "interval": args.interval, "bottom_frac": args.bottom_frac,
                "min_chars": args.min_chars, "min_conf": args.min_conf,
                "scratch": str(scratch),
                "screens_dir": str(images_dir), "screen_rel": rel + ".jpg",
                "start_s": rec.get("start_s", args.start_s),
                "end_margin": args.end_margin,
                "threshold": args.threshold, "quick": args.quick,
            })
        try:
            _run_pool(tasks, args, status, status_path)
        finally:
            shutil.rmtree(scratch, ignore_errors=True)

    report = _write_report(status_path, name, status["params"],
                           root.resolve().as_uri())
    if status["files"]:
        console.print()
        console.print(_summary_table(status["files"]))
    console.print()
    console.print(Text.assemble(("report  ", SUBTEXT),
                                (str(report), f"link {report.as_uri()}")))
    console.print()


def _check_tools():
    """Fail early: a missing OCR package would make every worker die on start."""
    missing = [t for t in ("ffmpeg", "ffprobe") if not shutil.which(t)]
    if not importlib.util.find_spec("rapidocr_onnxruntime"):
        missing.append("rapidocr-onnxruntime (python package)")
    if missing:
        sys.exit("hardsub-scan: missing " + ", ".join(missing))


def main():
    ap = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=_EPILOG)
    ap.add_argument("show",
                    help="show name; state goes under <results-dir>/<show>/<season>/")
    ap.add_argument("seasons", nargs="+", type=Path,
                    help="season folder(s) to scan")
    ap.add_argument("-o", "--results-dir", type=Path, default=DEFAULT_RESULTS,
                    help="where state and reports go (default: results/ next "
                         "to this script)")
    ap.add_argument("--start-s", type=float, default=600.0,
                    help="seconds into each episode where sampling begins (default 600)")
    ap.add_argument("--end-margin", type=float, default=600.0,
                    help="stop sampling this many seconds before the end, "
                         "where the credits are (default 600)")
    ap.add_argument("--interval", type=float, default=10.0,
                    help="seconds between sampled frames (default 10)")
    ap.add_argument("--bottom-frac", type=float, default=0.18,
                    help="fraction of frame height treated as the subtitle band")
    ap.add_argument("--threshold", type=float, default=0.05,
                    help="flag a video when this fraction of samples has text")
    ap.add_argument("--min-chars", type=int, default=2)
    ap.add_argument("--min-conf", type=float, default=0.5)
    ap.add_argument("--workers", type=int, default=8)
    ap.add_argument("--force", action="store_true",
                    help="rescan files already present in status.json")
    ap.add_argument("--quick", action="store_true",
                    help="stop OCR on a file once enough frames have text to "
                         "flag it; its Subs %% is then a lower bound and its "
                         "captured lines cover only the frames read")
    ap.add_argument("--limit", type=int, default=0,
                    help="scan only the first N files (smoke tests)")
    args = ap.parse_args()

    missing = [str(s) for s in args.seasons if not s.exists()]
    if missing:
        sys.exit("hardsub-scan: not found: " + ", ".join(missing))
    _check_tools()

    results_root = args.results_dir.expanduser()
    results_root.mkdir(parents=True, exist_ok=True)
    for season in args.seasons:
        _scan_root(season, args, results_root)


if __name__ == "__main__":
    main()
