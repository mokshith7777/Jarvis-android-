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


## Motion MCP video generation

Telegram video prompts are routed to Motion through the worker's remote MCP client. Configure the Motion MCP API credential only in the Termux shell environment; never commit it to Git or paste it into Telegram.

```bash
export MOTION_MCP_URL="https://mcp.motion.so/mcp"
export MOTION_API_KEY="YOUR_MOTION_API_KEY"
python3 termux_worker/jarvis_worker.py
```

The worker uses the Motion MCP `create_video` tool, discovers its input schema, checks the session status, downloads the completed MP4 into `$HOME/jarvis-output`, and returns the local path to the Android app. The app then sends the MP4 to the paired Telegram owner chat.

Example Telegram message:

```
generate video A cinematic 20-second product teaser with bold typography and dramatic transitions
```

Motion generation may consume account credits. Confirm your Motion account's available credits and terms before sending a generation request. If the Motion MCP server's tool schema or authentication method changes, the worker will fail closed rather than silently falling back to local generation.

The worker remains loopback-only on `127.0.0.1:9000`. Do not expose it to the public internet. Keep the Motion credential in the Termux environment and rotate it if it is exposed.
