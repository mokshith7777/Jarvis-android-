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

## JARVIS Local model profiles (v3.6)

The Android API Configuration screen exposes two JARVIS-branded choices. The actual GGUF files remain in Termux storage and are not packaged inside the APK.

| JARVIS profile | Underlying GGUF | Approximate file size | Minimum free RAM enforced by worker |
| --- | --- | ---: | ---: |
| JARVIS Local | Llama 3.2 1B Instruct, Q4_K_M | 0.81 GB | 1,200 MB |
| JARVIS Local High | Qwen2.5 3B Instruct, Q4_K_M | 1.93 GB | 4,096 MB |

These are general instruction models, not specialist coding fine-tunes. They can assist with everyday questions, summaries, basic coding and analysis, but output quality depends on the prompt and available context. The High profile is not expected to run on a 2 GB RAM tablet.

Download the model files once in Termux:

```bash
mkdir -p "$HOME/models"
cd "$HOME/models"

wget -c -O jarvis-local-llama-3.2-1b-q4_k_m.gguf \
  "https://huggingface.co/tensorblock/Llama-3.2-1B-Instruct-GGUF/resolve/main/Llama-3.2-1B-Instruct-Q4_K_M.gguf"

wget -c -O jarvis-local-high-qwen2.5-3b-q4_k_m.gguf \
  "https://huggingface.co/tensorblock/Qwen2.5-3B-Instruct-GGUF/resolve/main/Qwen2.5-3B-Instruct-Q4_K_M.gguf"

export JARVIS_MODEL_PATH="$HOME/models/jarvis-local-llama-3.2-1b-q4_k_m.gguf"
export JARVIS_MODEL_HIGH_PATH="$HOME/models/jarvis-local-high-qwen2.5-3b-q4_k_m.gguf"
export JARVIS_LOCAL_MIN_FREE_RAM_MB=1200
export JARVIS_HIGH_MIN_FREE_RAM_MB=4096
export LLAMA_SERVER_BIN="$HOME/src/llama.cpp/build/bin/llama-server"

python3 termux_worker/jarvis_worker.py
```

Keep the worker running in Termux while JARVIS uses the local provider. In JARVIS API Configuration, choose provider **JARVIS Local**, then select **JARVIS Local** or **JARVIS Local High**. The app sends that profile ID to the worker; the worker starts only the selected model and unloads the previous model before switching.

The worker exposes `GET /v1/models` and reports each profile's configured state from `GET /health`. If a model file is missing or available RAM is below its safety threshold, the worker returns a clear error instead of attempting a likely out-of-memory load.

**Lenovo Tab M8 (2 GB RAM):** the previously measured 575 MB available RAM is below the 1,200 MB minimum for JARVIS Local, and far below the 4,096 MB minimum for JARVIS Local High. The profiles can be configured and downloaded, but inference on this tablet is not currently validated and will be blocked by the memory guard. Use a higher-memory Android device for these model sizes.

Model weights are separate downloads and do not increase the APK's installed package size. Check the original model licenses and the quantized repository terms before distributing model files.
