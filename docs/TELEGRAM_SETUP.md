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

## 4. Use Telegram as the JARVIS control center

Send `/menu` to open the inline-button control center. It is designed to mirror the major capability areas of the Android app:

| Telegram section | App capabilities surfaced |
|---|---|
| Dashboard | Agent state, active task, current step, JARVIS phase, accessibility and Telegram status |
| Agent & Chat | Agent/chat/JARVIS modes, natural-language command routing, pause, resume and cancel |
| Device & Screen | Screenshot, screen reading, diagnostics, installed apps, usage, network audit, volume and torch |
| Voice | Voice status, voice profiles and voice feedback; microphone capture and listening controls remain local-only |
| Memory & Skills | Saved facts, learned skills, memory search/add prompts and skill replay prompts |
| Tasks & Calendar | To-dos, reminders, morning briefing and calendar overview |
| Workflows | Study/work/cinema/night modes, routines, macro recorder and Hermes self-evolution |
| Connectors | WhatsApp, Gmail, Calendar, Drive, YouTube, Web Search, Outlook, Slack, Telegram and Notion bridge health |
| App Settings | AI provider presets, app mode, skill memory, workflows, local privacy, risk confirmations, macro recorder and auto-speak |
| Permissions | Current Android permission status and instructions for completing grants on-device |
| Task History | Recent agent task outcomes |
| Research & Tools | Web search, news, weather, translation, sports, finance, vision and screen summarization |
| Productivity | Notes, tasks, reminders, inbox summary, email triage, message drafting and multi-task planning |
| Smart Home | Home Assistant status, devices and scenes when configured |
| Security & Sensors | Sentry, network audit, diagnostics, local-only sound radar and airspace radar |
| Media & Creation | Local worker image generation, storyboard/video and media editing when configured |
| Local Worker | Worker health and supported local processing tasks |
| More Agent Modules | Air gestures, charging telemetry, commute/traffic, airspace radar, floating copilot, Code Black, Polyglot Diplomat, form filling, storage and automatic recovery status |
| Proactive Assistant | Morning, night, study, task-review, meeting and battery notification preferences |

You can also send ordinary natural-language messages. The Telegram bridge forwards them to the same JARVIS command router used by the Android app rather than maintaining a separate command brain.

### Commands

| Command | Purpose |
|---|---|
| `/start`, `/help`, `/menu` | Open the JARVIS control center |
| `/status`, `/dashboard` | Show live agent/device status |
| `/screenshot` | Send a screenshot when Android permissions allow it |
| `/pause` | Pause the active agent task |
| `/resume` | Resume a paused task |
| `/cancel`, `/stop` | Cancel the active task |

High-risk agent actions display an approval prompt in Telegram. Each approval/rejection button carries a unique, single-use token bound to that exact pending action and expires after two minutes. Stale buttons cannot approve a newer request. A rejected, stale or expired action is not executed. Telegram cannot enable or control microphone capture, start/stop listening, capture camera images, or grant/change Android permissions. Those operations require direct interaction with the Android device. Read-only permission and supported device status can be viewed remotely.

Task results and screenshots are returned only to the originating authorized private chat when available. Memory and task-history deletion use a separate second confirmation in Telegram.

## 5. Optional additional private chats

The **Allowed Private Chat IDs** field can allow additional one-to-one private Telegram chats. Keep it empty if only the paired owner chat should control JARVIS. Group and supergroup chats are never authorized, even if their IDs are entered. Only add private chat IDs you trust.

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
- The Telegram bridge runs inside the Android app and calls the app's shared JARVIS command router. That router can use the configured local worker, but this is not a separate Termux-hosted Codex CLI or MCP server connection. If you need Codex CLI on another device to be controlled from Telegram, that remains a separate bridge integration.
- Do not expose the Termux worker or Android control endpoints to the public internet. Use authenticated private networking and explicit approval for remote device actions.
