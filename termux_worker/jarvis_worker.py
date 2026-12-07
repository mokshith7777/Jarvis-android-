#!/usr/bin/env python3
"""Loopback-only JARVIS worker for Termux. No API keys or cloud inference."""
import html
import uuid
import ipaddress
import json
import os
import re
import shutil
import socket
import subprocess
import threading
import time
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import quote_plus, urlparse, parse_qs
from urllib.request import Request as UrlRequest, urlopen, build_opener, HTTPRedirectHandler

from fastapi import FastAPI, HTTPException, Request
from fastapi.responses import FileResponse
from pydantic import BaseModel

HOST = "127.0.0.1"
PORT = int(os.getenv("JARVIS_WORKER_PORT", "9000"))
LLAMA_PORT = int(os.getenv("JARVIS_LLAMA_PORT", "9001"))
MODEL = os.getenv("JARVIS_MODEL_PATH", "")
MODEL_HIGH = os.getenv("JARVIS_MODEL_HIGH_PATH", "")
LOCAL_MIN_FREE_RAM_MB = int(os.getenv("JARVIS_LOCAL_MIN_FREE_RAM_MB", "1200"))
HIGH_MIN_FREE_RAM_MB = int(os.getenv("JARVIS_HIGH_MIN_FREE_RAM_MB", "4096"))
LLAMA = os.getenv("LLAMA_SERVER_BIN", shutil.which("llama-server") or "llama-server")
SD = os.getenv("SD_CLI_BIN", shutil.which("sd-cli") or "sd-cli")
SD_MODEL = os.getenv("SD_MODEL_PATH", "")
WHISPER = os.getenv("WHISPER_BIN", shutil.which("whisper-cli") or "whisper-cli")
WHISPER_MODEL = os.getenv("WHISPER_MODEL_PATH", "")
AUTO_EDITOR = os.getenv("AUTO_EDITOR_BIN", shutil.which("auto-editor") or "auto-editor")
FFMPEG = shutil.which("ffmpeg") or "ffmpeg"
OUT = Path(os.getenv("JARVIS_WORKER_OUTPUT", str(Path.home() / "jarvis-output"))).expanduser()
OUT.mkdir(parents=True, exist_ok=True)
app = FastAPI(title="JARVIS Local Worker", version="3.0.0")
lock = threading.RLock()
llama_process = None
active_model_id = None

# User-facing model names are deliberately JARVIS-branded. The underlying
# GGUF filenames stay in Termux storage and are never bundled into the APK.
def model_profiles():
    return {
        "jarvis-local": {
            "label": "JARVIS Local",
            "path": MODEL,
            "min_free_ram_mb": LOCAL_MIN_FREE_RAM_MB,
        },
        "jarvis-local-high": {
            "label": "JARVIS Local High",
            "path": MODEL_HIGH,
            "min_free_ram_mb": HIGH_MIN_FREE_RAM_MB,
        },
    }

def resolve_model_id(model_id):
    # Preserve settings saved by earlier JARVIS builds.
    if model_id == "local-vision":
        return "jarvis-local"
    if model_id not in model_profiles():
        raise HTTPException(400, "Unknown JARVIS Local model profile.")
    return model_id

class ChatBody(BaseModel):
    model: str = "jarvis-local"
    messages: list[dict]
    max_tokens: int = 1024
    temperature: float = 0.2
    stream: bool = False
class BrowseBody(BaseModel):
    query: str
class ImageBody(BaseModel):
    prompt: str
    output_path: str | None = None
class VideoBody(BaseModel):
    input_path: str
    output_path: str | None = None
class StoryBody(BaseModel):
    prompt: str
    scenes: int = 4
class MediaPathBody(BaseModel):
    input_path: str

def available_ram_mb():
    try:
        for line in Path("/proc/meminfo").read_text().splitlines():
            if line.startswith("MemAvailable:"):
                return int(line.split()[1]) // 1024
    except Exception:
        pass
    return 0

def safe_output_path(requested, default_name):
    root = OUT.resolve()
    candidate = Path(requested).expanduser() if requested else OUT / default_name
    if requested and not candidate.is_absolute():
        candidate = OUT / candidate
    output = candidate.resolve()
    if not output.is_relative_to(root) or output == root:
        raise HTTPException(400, "Output path must remain inside the JARVIS worker output directory.")
    return output

def run_cmd(args, timeout=3600):
    try:
        return subprocess.run(args, check=True, capture_output=True, text=True, timeout=timeout)
    except FileNotFoundError as exc:
        raise HTTPException(503, "Missing local executable: " + args[0]) from exc
    except subprocess.CalledProcessError as exc:
        raise HTTPException(500, (exc.stderr or exc.stdout or str(exc))[-3000:]) from exc
    except subprocess.TimeoutExpired as exc:
        raise HTTPException(504, "Timed out running " + args[0]) from exc

def stop_llama():
    global llama_process, active_model_id
    if llama_process is not None and llama_process.poll() is None:
        llama_process.terminate()
        try:
            llama_process.wait(timeout=15)
        except subprocess.TimeoutExpired:
            llama_process.kill()
            llama_process.wait(timeout=5)
    llama_process = None
    active_model_id = None

def ensure_llama(model_id="jarvis-local"):
    global llama_process, active_model_id
    selected_id = resolve_model_id(model_id)
    profile = model_profiles()[selected_id]
    model_path = profile["path"]
    if not model_path or not Path(model_path).is_file():
        env_name = "JARVIS_MODEL_PATH" if selected_id == "jarvis-local" else "JARVIS_MODEL_HIGH_PATH"
        raise HTTPException(503, f"{profile['label']} is not installed. Set {env_name} to its GGUF file.")
    with lock:
        running = llama_process is not None and llama_process.poll() is None
        if running and active_model_id == selected_id:
            return
        # Only one model is resident at a time on mobile hardware.
        if running or active_model_id is not None:
            stop_llama()
        # Read MemAvailable only after the previous process has exited. If the
        # kernel value cannot be read, fail closed rather than assuming RAM is free.
        required_ram = int(profile["min_free_ram_mb"])
        # Process exit is synchronous above; allow the kernel a short window
        # to reclaim pages before deciding whether the next model can fit.
        ram = available_ram_mb()
        for _ in range(10):
            if ram >= required_ram:
                break
            time.sleep(0.5)
            ram = available_ram_mb()
        if ram <= 0:
            raise HTTPException(
                503,
                "Unable to read currently available RAM; refusing to start a model safely.",
            )
        if ram < required_ram:
            raise HTTPException(
                503,
                f"{profile['label']} requires at least {required_ram} MB currently available RAM; "
                f"this device reports {ram} MB after unloading the previous model. "
                "Close other apps or choose a smaller model.",
            )
        llama_process = subprocess.Popen([
            LLAMA, "-m", model_path, "--host", "127.0.0.1", "--port", str(LLAMA_PORT),
            "-c", os.getenv("JARVIS_CONTEXT_SIZE", "2048"),
            "-ngl", os.getenv("JARVIS_GPU_LAYERS", "0")
        ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        active_model_id = selected_id
        for _ in range(60):
            if llama_process.poll() is not None:
                active_model_id = None
                raise HTTPException(503, "llama-server exited during model startup.")
            try:
                with urlopen("http://127.0.0.1:" + str(LLAMA_PORT) + "/health", timeout=1):
                    return
            except Exception:
                time.sleep(1)
        stop_llama()
        raise HTTPException(504, "llama-server did not become ready.")

class PageText(HTMLParser):
    def __init__(self):
        super().__init__()
        self.parts = []
        self.hidden = 0
    def handle_starttag(self, tag, attrs):
        if tag in ("script", "style", "noscript", "svg"):
            self.hidden += 1
    def handle_endtag(self, tag):
        if tag in ("script", "style", "noscript", "svg") and self.hidden:
            self.hidden -= 1
    def handle_data(self, data):
        if not self.hidden:
            value = re.sub(r"\s+", " ", data).strip()
            if value:
                self.parts.append(value)

def validate_public_http_url(url):
    """Reject non-web schemes, credentialed URLs, and non-public DNS destinations."""
    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https") or not parsed.hostname:
        raise HTTPException(400, "Only public HTTP/HTTPS URLs are allowed.")
    if parsed.username is not None or parsed.password is not None:
        raise HTTPException(400, "URLs containing credentials are not allowed.")
    try:
        port = parsed.port or (443 if parsed.scheme == "https" else 80)
        addresses = socket.getaddrinfo(parsed.hostname, port, type=socket.SOCK_STREAM)
        if not addresses:
            raise ValueError("No DNS addresses")
        for address in addresses:
            ip = ipaddress.ip_address(address[4][0])
            if not ip.is_global:
                raise HTTPException(400, "Private, loopback, and reserved network targets are blocked.")
    except HTTPException:
        raise
    except Exception as exc:
        raise HTTPException(400, "Unable to validate destination host.") from exc

class ValidatingRedirectHandler(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        validate_public_http_url(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)

def extract_page(url):
    validate_public_http_url(url)
    req = UrlRequest(url, headers={"User-Agent": "Mozilla/5.0 JARVISLocal/3.0"})
    opener = build_opener(ValidatingRedirectHandler())
    try:
        with opener.open(req, timeout=15) as response:
            raw = response.read(1800000).decode(response.headers.get_content_charset() or "utf-8", "replace")
    except Exception as exc:
        raise HTTPException(502, "Page fetch failed: " + str(exc)) from exc
    parser = PageText()
    parser.feed(raw)
    return " ".join(parser.parts)[:12000]

@app.get("/health")
def health():
    sd_cli_path = shutil.which(SD) or (SD if Path(SD).is_file() else "")
    ffmpeg_path = shutil.which(FFMPEG) or (FFMPEG if Path(FFMPEG).is_file() else "")
    sd_model_ready = bool(SD_MODEL and Path(SD_MODEL).is_file())
    sd_cli_ready = bool(sd_cli_path)
    ffmpeg_ready = bool(ffmpeg_path)
    profiles = model_profiles()
    model_status = {
        model_id: {
            "label": profile["label"],
            "configured": bool(profile["path"] and Path(profile["path"]).is_file()),
            "min_free_ram_mb": profile["min_free_ram_mb"],
        }
        for model_id, profile in profiles.items()
    }
    return {
        "ok": True,
        "worker": "jarvis-local",
        "version": "3.2.0",
        "llama_running": bool(llama_process is not None and llama_process.poll() is None),
        "active_model": active_model_id,
        "model_configured": any(item["configured"] for item in model_status.values()),
        "models": model_status,
        "sd_cli_available": sd_cli_ready,
        "sd_model_configured": sd_model_ready,
        "ffmpeg_available": ffmpeg_ready,
        "video_generation_ready": sd_cli_ready and sd_model_ready and ffmpeg_ready,
        "available_ram_mb": available_ram_mb(),
        "output_dir": str(OUT),
    }

@app.get("/v1/models")
def list_models():
    profiles = model_profiles()
    return {
        "object": "list",
        "data": [
            {
                "id": model_id,
                "object": "model",
                "owned_by": "jarvis",
                "configured": bool(profile["path"] and Path(profile["path"]).is_file()),
                "min_free_ram_mb": profile["min_free_ram_mb"],
            }
            for model_id, profile in profiles.items()
        ],
    }

@app.post("/v1/chat/completions")
def chat(body: ChatBody):
    selected_id = resolve_model_id(body.model)
    ensure_llama(selected_id)
    payload = {**body.model_dump(), "model": selected_id, "stream": False}
    req = Request("http://127.0.0.1:" + str(LLAMA_PORT) + "/v1/chat/completions",
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"}, method="POST")
    try:
        with urlopen(req, timeout=300) as response:
            return json.loads(response.read().decode())
    except Exception as exc:
        raise HTTPException(502, "llama.cpp request failed: " + str(exc)) from exc

@app.post("/browse")
def browse(body: BrowseBody):
    query = body.query.strip()
    if not query:
        raise HTTPException(400, "Search query is required.")
    req = Request("https://html.duckduckgo.com/html/?q=" + quote_plus(query),
                  headers={"User-Agent": "Mozilla/5.0"})
    try:
        with urlopen(req, timeout=20) as response:
            page = response.read(1500000).decode("utf-8", "replace")
    except Exception as exc:
        raise HTTPException(502, "Search failed: " + str(exc)) from exc
    anchors = re.findall(r'<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>', page, re.I | re.S)
    results = []
    for href, title in anchors[:8]:
        target = html.unescape(href)
        if target.startswith("//duckduckgo.com/l/?"):
            target = parse_qs(urlparse("https:" + target).query).get("uddg", [target])[0]
        label = html.unescape(re.sub(r"<[^>]+>", "", title))
        results.append({"title": re.sub(r"\s+", " ", label).strip(), "url": target})
    pages = []
    for item in results[:3]:
        try:
            pages.append({"url": item["url"], "text": extract_page(item["url"])[:5000]})
        except HTTPException:
            continue
    return {"query": query, "results": results, "extracted_pages": pages}

def safe_input_path(requested):
    root = OUT.resolve()
    source = Path(requested).expanduser().resolve()
    if not source.is_relative_to(root) or not source.is_file():
        raise HTTPException(400, "Input media must be inside the JARVIS worker output directory.")
    return source

@app.post("/media/upload")
async def upload_media(request: Request, filename: str = "telegram-media.bin"):
    content_type = request.headers.get("content-type", "").split(";", 1)[0].lower()
    if not (content_type.startswith("image/") or content_type.startswith("video/")):
        raise HTTPException(415, "Only image and video uploads are accepted.")
    data = await request.body()
    if not data or len(data) > 20 * 1024 * 1024:
        raise HTTPException(413, "Media must be between 1 byte and 20 MB.")
    suffix = Path(filename).suffix.lower()
    allowed = {".mp4", ".mov", ".m4v", ".webm", ".mkv", ".jpg", ".jpeg", ".png", ".webp"}
    if suffix not in allowed:
        suffix = ".mp4" if content_type.startswith("video/") else ".jpg"
    target = OUT / ("telegram-" + uuid.uuid4().hex + suffix)
    target.write_bytes(data)
    return {"ok": True, "input_path": str(target), "size": len(data)}

@app.post("/media/video-preview")
def video_preview(body: MediaPathBody):
    source = safe_input_path(body.input_path)
    preview = OUT / ("preview-" + uuid.uuid4().hex + ".jpg")
    run_cmd([FFMPEG, "-y", "-i", str(source), "-vf",
             "fps=1/5,scale=320:-1,tile=2x2", "-frames:v", "1", str(preview)], timeout=240)
    if not preview.is_file() or preview.stat().st_size == 0:
        raise HTTPException(422, "Could not extract preview frames from this video.")
    import base64
    encoded = base64.b64encode(preview.read_bytes()).decode("ascii")
    preview.unlink(missing_ok=True)
    return {"ok": True, "mime_type": "image/jpeg", "base64": encoded}

@app.get("/media/download")
def download_media(path: str):
    source = safe_input_path(path)
    return FileResponse(source)

@app.post("/generate-image")
def generate_image(body: ImageBody):
    if not SD_MODEL or not Path(SD_MODEL).is_file():
        raise HTTPException(503, "Set SD_MODEL_PATH to a local Stable Diffusion model.")
    output = safe_output_path(body.output_path, "image-" + str(time.time_ns()) + ".png")
    with lock:
        stop_llama()
        output.parent.mkdir(parents=True, exist_ok=True)
        run_cmd([SD, "-m", SD_MODEL, "-p", body.prompt, "-o", str(output)], timeout=2400)
    return {"ok": True, "output_path": str(output)}



@app.post("/edit-video")
def edit_video(body: VideoBody):
    source = Path(body.input_path).expanduser()
    if not source.is_file():
        raise HTTPException(404, "Input video does not exist. Use a Termux-visible file path.")
    output = safe_output_path(body.output_path, "edited-" + str(time.time_ns()) + ".mp4")
    output.parent.mkdir(parents=True, exist_ok=True)
    stamp = str(time.time_ns())
    temp = OUT / ("trimmed-" + stamp + ".mp4")
    wav = OUT / ("trimmed-" + stamp + ".wav")
    subtitle = OUT / ("trimmed-" + stamp + ".srt")
    captions = False
    with lock:
        stop_llama()
        try:
            run_cmd([AUTO_EDITOR, str(source), "--edit", "audio:threshold=4%", "-o", str(temp)], timeout=3600)
            if WHISPER_MODEL and Path(WHISPER_MODEL).is_file():
                run_cmd([
                    FFMPEG, "-y", "-i", str(temp), "-vn", "-ac", "1",
                    "-ar", "16000", "-c:a", "pcm_s16le", str(wav)
                ], timeout=1800)
                run_cmd([WHISPER, "-m", WHISPER_MODEL, "-f", str(wav), "-osrt"], timeout=1800)
                captions = subtitle.is_file()
            vf = "scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920"
            af = "loudnorm=I=-16:TP=-1.5:LRA=11"
            if captions:
                vf += ",subtitles=" + str(subtitle).replace(":", r"\:")
            run_cmd([FFMPEG, "-y", "-i", str(temp), "-vf", vf, "-af", af, "-c:v", "libx264",
                     "-preset", "ultrafast", "-c:a", "aac", "-b:a", "128k", str(output)], timeout=3600)
        finally:
            for temporary in (temp, wav, subtitle):
                try:
                    temporary.unlink(missing_ok=True)
                except OSError:
                    pass
    return {"ok": True, "output_path": str(output), "captions_burned": captions,
            "aspect_ratio": "9:16", "audio_normalization": "EBU R128"}

@app.post("/generate-storyboard-video")
def storyboard(body: StoryBody):
    if not SD_MODEL or not Path(SD_MODEL).is_file():
        raise HTTPException(503, "Set SD_MODEL_PATH to a local Stable Diffusion model.")
    count = max(2, min(8, body.scenes))
    with lock:
        stop_llama()
        frames = []
        stamp = str(int(time.time()))
        for i in range(count):
            frame = OUT / ("story-" + stamp + "-" + str(i) + ".png")
            prompt = body.prompt + ", cinematic storyboard keyframe " + str(i + 1) + " of " + str(count)
            run_cmd([SD, "-m", SD_MODEL, "-p", prompt, "-o", str(frame)], timeout=2400)
            frames.append(frame)
        output = OUT / ("storyboard-" + stamp + ".mp4")
        args = [FFMPEG, "-y"]
        for frame in frames:
            args.extend(["-loop", "1", "-t", "4", "-i", str(frame)])
        filters, labels = [], []
        for i in range(len(frames)):
            filters.append("[" + str(i) + ":v]scale=1080:1920:force_original_aspect_ratio=increase,crop=1080:1920,zoompan=z='min(zoom+0.0008,1.08)':d=96:s=1080x1920:fps=24,setsar=1[v" + str(i) + "]")
            labels.append("[v" + str(i) + "]")
        filters.append("".join(labels) + "concat=n=" + str(len(frames)) + ":v=1:a=0[outv]")
        args.extend(["-filter_complex", ";".join(filters), "-map", "[outv]", "-pix_fmt", "yuv420p",
                     "-c:v", "libx264", str(output)])
        run_cmd(args, timeout=3600)
    return {"ok": True, "output_path": str(output), "scenes": count, "motion": "Ken Burns"}

if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host=HOST, port=PORT, log_level="info")
