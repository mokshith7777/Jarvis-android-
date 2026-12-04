"""JARVIS free GPU video worker for Kaggle / Colab / self-hosted GPU runtimes.

Implements the job API consumed by the Android app. It uses Diffusers AnimateDiff
for text-to-video. It never routes requests to paid inference APIs.
"""
import os
import re
import shutil
import subprocess
import threading
import time
import uuid
from pathlib import Path

import torch
from diffusers import AnimateDiffPipeline, MotionAdapter, EulerDiscreteScheduler
from fastapi import FastAPI, Header, HTTPException
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field

TOKEN = os.getenv("JARVIS_VIDEO_WORKER_TOKEN", "")
OUT = Path(os.getenv("JARVIS_VIDEO_OUTPUT", "/tmp/jarvis-video-output")).resolve()
OUT.mkdir(parents=True, exist_ok=True)
MAX_PIXELS = int(os.getenv("JARVIS_VIDEO_MAX_PIXELS", "589824"))
MAX_FRAMES = int(os.getenv("JARVIS_VIDEO_MAX_FRAMES", "96"))
app = FastAPI(title="JARVIS Open Video Worker", version="1.0.0")
jobs = {}
lock = threading.RLock()
cancel_flags = {}
pipelines = {}

class Generation(BaseModel):
    model: str = Field(min_length=3, max_length=200)
    prompt: str = Field(min_length=3, max_length=2000)
    resolution: str = "576x1024"
    duration_seconds: int = Field(default=4, ge=2, le=8)
    fps: int = Field(default=8, ge=6, le=24)
    output_format: str = "mp4"

def auth(authorization: str | None):
    if not TOKEN:
        raise HTTPException(503, "Worker token is not configured. Set JARVIS_VIDEO_WORKER_TOKEN.")
    if authorization != "Bearer " + TOKEN:
        raise HTTPException(401, "Invalid worker token.")

def dimensions(value):
    match = re.fullmatch(r"(\\d{3,4})x(\\d{3,4})", value)
    if not match:
        raise HTTPException(400, "Resolution must be WIDTHxHEIGHT.")
    width, height = map(int, match.groups())
    if width % 8 or height % 8 or width * height > MAX_PIXELS:
        raise HTTPException(400, "Resolution is unsupported or exceeds this worker's pixel budget.")
    return width, height

def get_pipeline(model_id):
    with lock:
        if model_id in pipelines:
            return pipelines[model_id]
        if not torch.cuda.is_available():
            raise RuntimeError("No CUDA GPU is available in this runtime. Retry when a free GPU is allocated.")
        if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", model_id):
            raise RuntimeError("Use a public Hugging Face repository ID for the AnimateDiff motion adapter.")
        # A standard SD 1.5 base model + AnimateDiff motion adapter.
        adapter = MotionAdapter.from_pretrained(model_id, torch_dtype=torch.float16)
        pipe = AnimateDiffPipeline.from_pretrained(
            os.getenv("JARVIS_VIDEO_BASE_MODEL", "runwayml/stable-diffusion-v1-5"),
            motion_adapter=adapter,
            torch_dtype=torch.float16,
            safety_checker=None,
            requires_safety_checker=False,
        )
        pipe.scheduler = EulerDiscreteScheduler.from_config(pipe.scheduler.config, beta_schedule="linear")
        pipe.enable_vae_slicing()
        pipe.enable_attention_slicing()
        pipe.to("cuda")
        pipelines[model_id] = pipe
        return pipe

def run_job(job_id, body):
    with lock:
        jobs[job_id]["status"] = "loading"
        jobs[job_id]["progress"] = 2
    try:
        width, height = dimensions(body["resolution"])
        frames = body["duration_seconds"] * body["fps"]
        if frames > MAX_FRAMES:
            raise RuntimeError(f"Requested {frames} frames exceeds worker limit {MAX_FRAMES}.")
        pipe = get_pipeline(body["model"])
        flag = cancel_flags[job_id]
        def callback(pipe, step, timestep, callback_kwargs):
            if flag.is_set():
                raise InterruptedError("Generation cancelled.")
            total = max(1, int(body.get("steps", 20)))
            with lock:
                jobs[job_id]["status"] = "processing"
                jobs[job_id]["progress"] = min(90, 10 + int(80 * (step + 1) / total))
            return callback_kwargs
        with lock:
            jobs[job_id]["status"] = "processing"
        result = pipe(
            prompt=body["prompt"],
            num_frames=frames,
            height=height,
            width=width,
            num_inference_steps=20,
            guidance_scale=7.5,
            callback_on_step_end=callback,
        )
        if flag.is_set():
            raise InterruptedError("Generation cancelled.")
        frames_out = result.frames[0]
        gif_path = OUT / f"{job_id}.gif"
        mp4_path = OUT / f"{job_id}.mp4"
        frames_out[0].save(gif_path, save_all=True, append_images=frames_out[1:], duration=int(1000 / body["fps"]), loop=0)
        command = ["ffmpeg", "-y", "-i", str(gif_path), "-an", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(mp4_path)]
        subprocess.run(command, check=True, capture_output=True, timeout=180)
        gif_path.unlink(missing_ok=True)
        if not mp4_path.is_file() or mp4_path.stat().st_size < 1024:
            raise RuntimeError("FFmpeg did not produce a valid MP4.")
        with lock:
            jobs[job_id].update(status="completed", progress=100, video_url=f"/v1/video/files/{job_id}.mp4")
    except InterruptedError:
        with lock:
            jobs[job_id].update(status="cancelled", progress=0)
    except Exception as exc:
        with lock:
            jobs[job_id].update(status="failed", error=str(exc)[:500], progress=0)
    finally:
        cancel_flags.pop(job_id, None)
        if torch.cuda.is_available():
            torch.cuda.empty_cache()

@app.get("/health")
def health():
    return {"status": "online", "worker": "jarvis-diffusers-video", "cuda_available": torch.cuda.is_available(), "free_gpu": torch.cuda.is_available(), "max_frames": MAX_FRAMES, "max_pixels": MAX_PIXELS, "pipelines_loaded": len(pipelines)}

@app.get("/v1/video/models")
def models(authorization: str | None = Header(default=None)):
    auth(authorization)
    return {"models": [
        {"id": "guoyww/animatediff-motion-adapter-v1-5-2", "pipeline": "animatediff", "task": "text-to-video"},
        {"id": "guoyww/animatediff-motion-adapter-v1-5-3", "pipeline": "animatediff", "task": "text-to-video"}
    ], "custom_huggingface_model_ids_supported": True}

@app.post("/v1/video/generations", status_code=202)
def create_generation(body: Generation, authorization: str | None = Header(default=None)):
    auth(authorization)
    if body.output_format != "mp4":
        raise HTTPException(400, "Only MP4 output is supported.")
    dimensions(body.resolution)
    frames = body.duration_seconds * body.fps
    if frames > MAX_FRAMES:
        raise HTTPException(400, f"Requested {frames} frames; this worker limit is {MAX_FRAMES}.")
    job_id = uuid.uuid4().hex
    with lock:
        jobs[job_id] = {"id": job_id, "status": "queued", "progress": 0}
        cancel_flags[job_id] = threading.Event()
    threading.Thread(target=run_job, args=(job_id, body.model_dump()), daemon=True).start()
    return jobs[job_id]

@app.get("/v1/video/generations/{job_id}")
def generation_status(job_id: str, authorization: str | None = Header(default=None)):
    auth(authorization)
    with lock:
        if job_id not in jobs:
            raise HTTPException(404, "Generation job not found.")
        return jobs[job_id]

@app.delete("/v1/video/generations/{job_id}")
def cancel_generation(job_id: str, authorization: str | None = Header(default=None)):
    auth(authorization)
    with lock:
        if job_id not in jobs:
            raise HTTPException(404, "Generation job not found.")
        flag = cancel_flags.get(job_id)
        if flag:
            flag.set()
        return {"id": job_id, "status": "cancelling"}

@app.get("/v1/video/files/{filename}")
def download_video(filename: str, authorization: str | None = Header(default=None)):
    auth(authorization)
    if not re.fullmatch(r"[a-f0-9]{32}\\.mp4", filename):
        raise HTTPException(400, "Invalid output filename.")
    path = (OUT / filename).resolve()
    if not path.is_relative_to(OUT) or not path.is_file():
        raise HTTPException(404, "MP4 file not found.")
    return FileResponse(path, media_type="video/mp4", filename=filename)
