# JARVIS free GPU video worker

This optional worker is the inference runtime for the single JARVIS Android app. It is designed for a user-controlled Kaggle notebook, Colab runtime, or self-hosted CUDA machine. The Android app calls its job API; it does not run multi-gigabyte video diffusion weights on the phone.

## Supported pipeline in this worker

- AnimateDiff text-to-video using a Hugging Face motion-adapter repository and a Stable Diffusion 1.5 base checkpoint.
- User-supplied public Hugging Face motion-adapter IDs, subject to Diffusers compatibility and the model's license.
- MP4 encoding with FFmpeg.
- Job status, progress, cancellation, and authenticated output download.

Stable Video Diffusion is an image-to-video pipeline, not a text-only pipeline. This initial worker release does not expose its image-conditioning upload UI; do not select an SVD checkpoint as an AnimateDiff motion adapter. SVD integration requires an input-image upload path and a dedicated pipeline adapter.

## Runtime setup

Use a GPU runtime only when one is actually allocated. Free Kaggle/Colab GPU quotas and availability are not guaranteed. The worker returns a clear error if CUDA is unavailable. It never calls a paid inference provider.

Install dependencies from `requirements.txt`, and install FFmpeg through the runtime's package manager. Set a long random access token in the environment:

```bash
export JARVIS_VIDEO_WORKER_TOKEN='replace-with-a-long-random-secret'
export JARVIS_VIDEO_BASE_MODEL='runwayml/stable-diffusion-v1-5'
export JARVIS_VIDEO_MAX_FRAMES=96
export JARVIS_VIDEO_MAX_PIXELS=589824
uvicorn video_gpu_worker.app:app --host 0.0.0.0 --port 7860
```

Expose the worker only through a trusted HTTPS tunnel or private endpoint. Do not publish the token in a notebook output, source file, public repository, or logs. Configure the HTTPS endpoint, same token, and adapter repository ID in JARVIS > Stark Command Center > AI Video Generation.

## API contract

- `GET /health` — runtime and CUDA readiness.
- `GET /v1/video/models` — supported model profile and custom adapter support.
- `POST /v1/video/generations` — JSON: `model`, `prompt`, `resolution`, `duration_seconds`, `fps`, `output_format: mp4`.
- `GET /v1/video/generations/{id}` — queued/loading/processing/completed/failed/cancelled and progress.
- `DELETE /v1/video/generations/{id}` — request cancellation.
- `GET /v1/video/files/{id}.mp4` — authenticated MP4 download.

All generation and file endpoints require `Authorization: Bearer <token>`. The Android app stores this token using Android secure storage and refuses cross-origin file downloads with the credential.

## Limits and caveats

The worker is a single-process prototype intended for a personal GPU session, not a multi-user production service. Jobs are in memory and are lost if the notebook/runtime stops. Generation speed, resolution and output quality depend on available VRAM. The configured default limits cap frames and pixels to reduce out-of-memory failures. Check every model's license and usage restrictions before downloading or deploying it.
