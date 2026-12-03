# Telegram setup and pairing

Telegram is an optional remote channel for JARVIS PRO. The Android app's built-in chat remains the primary interface. In this repository, the Android app itself calls the Telegram Bot API using long polling; this is **not** a Termux-hosted bot process and does not automatically connect Telegram to the Codex CLI.

## 1. Create or select your bot

1. Open Telegram and start a private chat with **@BotFather**.
2. Send `/newbot` if you need a new bot, then follow BotFather's prompts for a display name and unique username.
3. Copy the bot token shown by BotFather. Treat it like a password: do not paste it into GitHub, source files, screenshots, issues, or ChatGPT messages.
4. If the token has ever been exposed, revoke it through BotFather and replace it in JARVIS.

If you already have a bot such as `@Codxjar_bot`, you can use its existing token. You do not need to create another bot.

## 2. Configure JARVIS PRO

1. Install and open the JARVIS PRO APK.
2. Open **Settings → Telegram Remote Bridge**.
3. Paste the bot token into **Telegram Bot Token**.
4. Tap **Save Telegram settings**.
5. Tap **Test connection**. JARVIS should display the bot username. If it reports an invalid token, re-copy the current token from BotFather.
6. Turn on **Enable Telegram Remote Bridge**. The connection status should show that polling is active.

The token is stored through the app's secure-storage service, not in the repository. Do not export or share app backups containing secrets.

## 3. Pair your private Telegram chat

Pairing is intentionally started from the Android app. An unknown Telegram user cannot claim the bot simply by sending `/start`.

1. Keep Telegram Remote Bridge enabled.
2. In JARVIS Settings, tap **Generate pairing code**.
3. Open a **private one-to-one chat** with your bot. Tap Start or send `/start`.
4. Copy the six-digit code displayed in JARVIS and send `/pair 123456` (replace the example with your code).
5. JARVIS replies that pairing is complete. The owner chat ID appears in Settings.

The pairing code is generated locally, held in memory, expires after five minutes, and can be used once. If it expires, generate a new one. To transfer ownership, use **Unpair** first and then generate a fresh code.

## 4. Use Telegram as a simple JARVIS chat bridge

Telegram is a chat transport, not a second dashboard. There are no inline control menus or subsystem buttons. Send an ordinary message and the Android app forwards it to the same JARVIS runtime used by the APK chat. The result is returned to this private Telegram chat. Messages sent inside the APK remain in the APK chat.

The bot exposes only these everyday commands:

| Command | Purpose |
|---|---|
| **/start** | Show bridge help; **/start TASK** starts a task |
| **/status** | Show agent, current task, provider/model and battery status |
| **/pause** | Pause the active task |
| **/resume** | Resume a paused task |
| **/stop** | Stop the active task |
| **/battery** | Show battery level, charging state and temperature when Android reports it |
| **/tokens** | Show provider-reported token usage since the app started |
| **/approve TOKEN**, **/reject TOKEN** | Approve or reject an exact pending action using its one-time token |

High-risk actions require explicit approval. Approval tokens are single-use, bound to the pending action and expire after two minutes. Microphone capture/listening, camera activation and Android permission grants remain device-local; Telegram cannot trigger them.

### Photos and videos

- Send a photo directly to the paired private chat. JARVIS downloads it in the Android app and asks the configured AI model to analyze it. The selected model must support image input.
- Send a video directly. JARVIS transfers it to the configured local Termux worker, extracts representative frames with FFmpeg and asks the configured vision-capable model to analyze them.
- To edit a video, attach it with a caption such as **edit this video**. The local worker performs the edit and returns the resulting video.
- To generate an image, send **generate image DESCRIPTION**.
- To generate a storyboard video, send **generate video DESCRIPTION**.

Media processing depends on the configured local worker, FFmpeg, the required local image model and a compatible AI vision model. If a dependency is unavailable, JARVIS returns an error instead of claiming that the media was processed. Telegram media downloads are limited to 20 MB in this implementation.

### AI configuration

Choose the AI provider, model, base URL and API key inside the Android app's AI settings. Telegram does not collect or change provider credentials. The Android app stores configured credentials in secure storage and sends sanitized responses to the paired chat. Token usage is provider-reported and may be unavailable for providers that omit usage metadata.

## 5. Private-chat access

Pairing is initiated from the Android app using a locally generated, one-time six-digit code that expires after five minutes. Only the paired owner identity in a direct private chat can issue commands. Group chats, mismatched sender/chat identities and unknown users are rejected. Keep any optional additional private-chat allow-list empty if only the owner should control the device.

## 6. Troubleshooting

- **Invalid token / Unauthorized:** Check that the token is current and has no extra spaces. If it was revoked, paste the replacement token and save.
- **Webhook configured:** This integration uses long polling. Another service may have registered a webhook for the same bot. Disable that webhook in the service that owns it before starting JARVIS polling. JARVIS deliberately does not delete another service's webhook automatically.
- **Conflict: terminated by other getUpdates request:** Only one active long-polling process should use a bot token. Stop the other bot process or disable its polling before enabling this integration.
- **No response:** Confirm the bridge is enabled, the owner chat is paired, internet access is available, and JARVIS has not been force-stopped.
- **Screenshot unavailable:** Check Android screen-capture/accessibility permission and the relevant app state. The user must initiate any Android system capture consent.

## Runtime and architecture limits

- Telegram polling runs inside the JARVIS Android app process. Android may suspend or terminate that process, so this integration is not a guaranteed always-on service.
- Keep the app available and exempt it from aggressive battery restrictions only if you want to improve background reliability. Android can still stop background work.
- The bot token is a credential. Anyone who obtains it may control the bot through Telegram's API.
- The Telegram bridge runs inside the Android app and calls the app's shared JARVIS command router. That router can use the configured local worker, but this is not a separate Termux-hosted Codex CLI or MCP server connection. Telegram is the only remote bridge exposed by this app; AI provider credentials and local worker configuration remain inside Android settings.
- Do not expose the Termux worker or Android control endpoints to the public internet. Use authenticated private networking and explicit approval for remote device actions.
