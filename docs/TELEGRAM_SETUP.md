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

## 4. Use the bot

Send ordinary text to ask JARVIS to run a task. Available commands:

| Command | Purpose |
|---|---|
| `/start` or `/help` | Show connection help |
| `/status` | Check task and accessibility status |
| `/screenshot` | Request a screenshot when Android permissions allow it |
| `/cancel` or `/stop` | Cancel the current task |

Task completion messages and the final screenshot are sent back to the originating chat when available. Android actions remain subject to the app's permissions and confirmation rules.

## 5. Optional additional chats

The **Optional numeric chat IDs** field can allow additional Telegram chats. Keep it empty if only the paired owner chat should control JARVIS. Only add chat IDs you trust. Pairing itself is restricted to private chats.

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
- This repository's Telegram service sends authorized messages to the app's task executor. It does **not** invoke a Termux Codex CLI process, an MCP server, or the separate Termux local worker. A Codex/Termux bridge must be implemented and secured as a separate integration; do not assume that configuring this bot enables it.
- Do not expose the Termux worker or Android control endpoints to the public internet. Use authenticated private networking and explicit approval for remote device actions.
