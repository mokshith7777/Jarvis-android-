# JARVIS Termux Worker

This worker is separate from the Android APK. Install and launch it manually in Termux:

    bash termux_worker/install_termux.sh
    export JARVIS_MODEL_PATH="$HOME/models/your-model.gguf"
    export LLAMA_SERVER_BIN="$HOME/src/llama.cpp/build/bin/llama-server"
    export WHISPER_BIN="$HOME/src/whisper.cpp/build/bin/whisper-cli"
    export WHISPER_MODEL_PATH="$HOME/models/ggml-base.en.bin"
    export SD_CLI_BIN="$HOME/src/stable-diffusion.cpp/build/bin/sd-cli"
    export SD_MODEL_PATH="$HOME/models/your-stable-diffusion-model.safetensors"
    python3 termux_worker/jarvis_worker.py

Download compatible model files yourself. The APK does not contain or silently fetch multi-gigabyte model weights. Select quantized models appropriate to available RAM. The worker binds only to 127.0.0.1:9000 and has no API-key authentication because it is loopback-only.

The worker exposes GET /health, POST /v1/chat/completions, POST /browse, POST /generate-image, POST /edit-video and POST /generate-storyboard-video. Image and video tasks stop the llama.cpp server before running to reduce memory pressure; the next chat request starts it again if sufficient RAM is available. Video editing uses auto-editor, FFmpeg, optional whisper.cpp captions, vertical 9:16 crop and audio loudness normalization.


## Free local Telegram video generation

Telegram commands matching `generate video <prompt>` use the local storyboard renderer. This path does not call Motion, paid video APIs, or remote inference services, and it does not require a video API key.

The renderer uses:
- Stable Diffusion.cpp (`sd-cli`) to create 4 scene keyframes locally.
- FFmpeg to assemble them into a vertical 9:16 MP4 with a slow cinematic Ken Burns pan/zoom effect.
- The Android app to send the finished MP4 back to the paired Telegram chat.

Configure a compatible local Stable Diffusion checkpoint:

```bash
export SD_CLI_BIN="$HOME/src/stable-diffusion.cpp/build/bin/sd-cli"
export SD_MODEL_PATH="$HOME/models/your-compatible-model.safetensors"
python3 termux_worker/jarvis_worker.py
```

The model weights are downloaded once and stored locally; check the model's license before use. The APK does not bundle model weights. Generation speed and reliability depend on the Android device's available RAM, CPU and thermal limits. Shorter prompts and fewer scenes reduce processing time. If the model is missing or the device cannot run it, JARVIS reports an error and does not silently fall back to a paid service.

Example Telegram message:

```
generate video A futuristic city at sunrise, cinematic neon lighting, dramatic atmosphere
```

The worker binds only to `127.0.0.1:9000`. Do not expose it to the public internet. Output files are stored in `$HOME/jarvis-output`.
