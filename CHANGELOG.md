# Changelog

## 3.7.0+370 — JARVIS PRO Personal AI Command Center

- Added mandatory post-splash Google and email/password account authentication when Firebase is configured.
- Added first-run Boss profile setup, editable account details, local JSON persistence and Firestore user-directory synchronization.
- Added structured Firebase Analytics events for app opens, authentication, profile completion, feature use and AI provider selection.
- Added owner-scoped Firestore rules with owner-admin read access.
- Improved SENTRY front-camera capture with 3A warmup, supported JPEG sizing, explicit image quality controls and cleanup.
- Added opt-in, owner-authorized Telegram screen snapshots with JPEG compression, protected-screen handling, Task History logging and local status notification.
- Upgraded the private SQLite/FTS memory index to schema v2, added overlapping chunks, hybrid retrieval, memory search and text/Markdown import.
- Added wake-word and duplex voice controls, sentence-chunked speech and reactive overlay state.
- Added persisted proactive rules, disabled starter templates, event evaluation, cooldowns, quiet hours and rule management.
- PDF text extraction and full on-device voice/camera/automation validation remain outstanding; no build or test result is claimed until CI completes.


## 3.5.0+350 — Firebase identity and Google Calendar

- Added optional Firebase Authentication through Google Sign-In without requiring a Firebase account for local JARVIS features.
- Separated Google Calendar event permission from Firebase sign-in; Calendar access is requested only after a distinct user action.
- Added explicit Calendar reauthorization after app restarts and invalid/expired access tokens.
- Added guarded event creation, event refresh, account disconnect, and clearer authorization error states.
- Preserved local-first To-Do items and reminders when Google services are unavailable.
- Preserved the existing guarded local reminder and notification lifecycle.
- Retained the existing application ID, local data stores, Telegram owner authorization, and visible SENTRY foreground-service behavior.

## 3.4.0+340 — Open-source AI video generation workspace

- Added an in-app AI Video Generation workspace to the existing JARVIS command center.
- Added a secure configurable GPU-worker client with queued-job polling, cancellation, MP4 validation, local storage and sharing.
- Added a free CUDA Diffusers/AnimateDiff worker for user-controlled Kaggle, Colab or self-hosted GPU sessions.
- Explicitly separated video diffusion inference from chatbot LLMs; no paid inference fallback is used.
- Stable Video Diffusion image-conditioning UI is not yet included; this release's worker supports AnimateDiff text-to-video.


## 3.3.4+334 — Local media diagnostics

- Added worker health checks for the local Stable Diffusion CLI, configured model file, and FFmpeg before starting storyboard video generation.
- Telegram now reports missing local dependencies and sanitized worker errors instead of a generic failure message.
- Preserved the existing Android package ID and single-app installation identity.


## 3.3.3+333 — Telegram-only chat bridge (development)

- Replaced the Telegram inline command-centre menus with a minimal private chat bridge and status/task/battery/token commands.
- Kept AI provider, model, base URL and API-key configuration inside the Android app.
- Added Telegram photo/video intake and local-worker media processing paths.
- Added local worker upload, video-frame preview and generated-output download endpoints.
- Preserved owner/private-chat authorization, credential redaction, device-local microphone/camera/permission boundaries and explicit approvals.
- Removed the Connectors navigation entry from the Android home drawer; Telegram is the only exposed remote bridge.
- Development only; requires CI and Android/device verification before any release.

## 3.3.2+332 — Telegram bridge privacy and release hardening (2026-12-03)

- Blocked remote microphone aliases and camera/optical command aliases at the policy layer, with additional remote-mode guards around microphone startup and camera capture paths.
- Bound Telegram high-risk approval and rejection callbacks to unique, single-use, expiring per-action tokens; stale buttons cannot approve a later action.
- Added regression coverage for sensor-command aliases, mixed status/action requests, and approval-token matching.
- CI release publication now requires the APK signing certificate SHA-256 fingerprint to match `JARVIS_RELEASE_CERT_SHA256`; debug and unverified signed artifacts remain test-only.
- Bumped the development source version to 3.3.2+332. No public release has been published for this version.

## 2026-12-03 — Expand Telegram into the JARVIS PRO remote control center

- Added Telegram inline keyboards and callback-query support for navigable subsystem menus.
- Added feature sections for dashboard, agent/chat modes, device/screen, voice, memory/skills, tasks/calendar, workflows, connectors, app settings, permissions, history, research/tools, productivity, smart home, security/sensors, media/creation and local worker.
- Routed Telegram natural-language requests through the shared JARVIS command router rather than only the screen-task executor.
- Added remote-aware speech handling so Telegram requests do not activate microphone capture or speak responses aloud on the phone.
- Connected screen-agent tasks to their originating Telegram chat for results and screenshots.
- Added expiring, exact-action approval buttons for high-risk remote agent actions.
- Added provider presets and voice-profile selection without exposing API keys or connector credentials.
- Kept microphone activation, Android permission grants and sensitive local setup on-device.
- Updated Telegram setup documentation to describe feature coverage and runtime limits.

## 2026-12-03 — Telegram bridge setup and pairing rework

- Added Telegram token validation using `getMe` and a webhook compatibility check before polling.
- Replaced undocumented auto-pairing expectations with a locally generated, one-time six-digit owner pairing code that expires after five minutes.
- Restricted owner pairing to private chats; unauthorized chats cannot execute tasks.
- Added explicit connection status, bot identity, test-connection, and pairing controls to JARVIS Settings.
- Added `/start` and `/help` responses plus a documented setup, pairing, and troubleshooting guide.
- Clarified that this integration polls Telegram from the Android app process and does not currently invoke the Termux Codex CLI or MCP bridge.
- Kept the existing main branch unchanged; changes are isolated on `feature/telegram-setup-rework`.

## 2026-11-21 — Security review and CI publishing hardening

- Fixed Gradle wrapper distribution URL parsing; wrapper verification passed in an earlier CI run, but the latest CI run failed on a Dart syntax error that has since been corrected.
- CI builds are separated from publishing; GitHub Releases are created only from matching version tags with configured private signing secrets.
- Release publishing refuses to overwrite an existing tag and includes checksum, verification, and security notice.
- Existing v3.3.1 APK is debug-signed for testing, not a production release.
- Home Assistant token migration removes legacy plaintext preference after secure-storage migration.
- Home Assistant URL validator distinguishes local/private IP addresses from arbitrary hostnames; HTTP is limited to local/private targets and remote instances require HTTPS.
- Added regression tests for URL normalization, local IPv4/IPv6, remote HTTPS, and rejection of credentials/query/fragment.
- Removed the release-note mutation workflow to avoid unnecessary automated changes to published releases.
- Updated README and SECURITY.md publishing instructions and permissions.

## 3.3.1+331 — Cinematic branding integration

- Added `video_player` and registered the `assets/branding/` directory in Flutter assets.
- Plays the committed cinematic splash video full-screen on launch, fades to the app on completion, and supports tap-to-skip.
- Flutter tests bypass the video splash; initialization errors use a short static fallback.
- CI generates legacy and adaptive launcher icon assets at all Android densities from the committed source PNG, with #050505 adaptive background. Generated files are build-workspace-only and are not pushed back to `main`.
- Published as GitHub Release v3.3.1. This existing release APK is debug-signed and intended for testing only, not production. CI verifies package/version identity and APK signature.

## 3.3.0+330 — Earlier source update (superseded)

- Main branch app version set to 3.3.0+330.
- Existing animated splash refreshed with metallic cyan JARVIS title, crimson PRO title, and the subtitle PERSONAL AI COMMAND CENTER.
- Added a central metallic-style J monogram to the existing reactor animation.
- **Pending:** user-provided cinematic MP4 splash and launcher icon image are not yet committed to the repository; this version is not ready for a public release APK.
- Do not label an APK as containing the video/icon until those assets are integrated and verified.

## 3.3.0+330 — Development build (not a public release; historical notes)

- Development version number prepared on feature branch.
- README refreshed to show the latest public release and in-development status.
- CI build #200 passed Flutter analysis, tests, release APK build, identity/signature verification, and artifact upload.
- New reactor launcher icon and cinematic splash assets have been prepared but are **not yet integrated into the Android project or this APK**.
- The build artifact is available from the Actions run, not from the public Releases page.

## 3.2.0+320 — Development branch

- AI gateway and provider fallback routing.
- Provider configuration and telemetry/cooldown circuit breaker.
- Local-first appointments and calendar export.
- Opt-in call triage using permission-gated metadata only.
- Explicit Telegram summary actions; no automatic sends.

## 3.0.0+300

- Defaulted to JARVIS Local Index AI at http://127.0.0.1:9000/v1 with model local-vision.
- Added local backend host recognition for loopback, private LAN, Tailscale and .local.
- Added native Android SQLite/FTS4 memory with 30-minute content-hash deduplication, search, stats and wipe.
- Added explicitly opt-in, throttled social-screen and notification indexing for the allowlisted apps.
- Added separate Termux local worker for llama.cpp, local browsing, image generation, video editing and storyboard rendering.
- Preserved v2.1.3 microphone lifecycle, Always-On privacy migration, media audio-focus protection and Gradle 9.3.1 wrapper bootstrap.

### Preserved fixes
- 2a64717: native one-shot SpeechRecognizer cancel/destroy lifecycle.
- mic_privacy_migration_v1: Always-On OFF by default; JARVIS mode alone does not start capture.
- isMediaPlaybackActive: existing media playback suppression in MainActivity.kt retained.
- Gradle 9.3.1 wrapper is committed in `android/gradle/wrapper/`; CI verifies it rather than regenerating wrapper files.

### Privacy
- Social indexing is OFF by default and explicitly user-controlled.
- Screen capture is scroll-triggered, allowlisted and throttled to 3.5 seconds.
- Notification indexing uses the same opt-in and allowlist.
- Indexed content is stored in app-private SQLite; clear index wipes source and FTS tables.

### CI recovery note

- Initial v3 test run: 68 passed, 1 failed because local-index MethodChannel calls were intentionally fire-and-forget but raised MissingPluginException in Flutter unit tests without an Android host. Correction: LocalIndexService now treats MissingPluginException and PlatformException as an unavailable native index and safely returns empty/no-op results. Android production calls still use the same native bridge.

- CI analyzer recovery: removed an unused notification argument left after converting Sentry reporting to text-only motion telemetry; `flutter analyze --no-fatal-infos` treats warnings as failures.

- CI workflow correction: replaced over-escaped sed grouping in version extraction with shell parameter expansion so pubspec version and build code are read reliably.
- Voice command parsing correction: normalized raw-regex whitespace escapes in local worker triggers.

- Termux media pipeline correction: use auto-editor's documented `-o` output flag, and run FFmpeg loudness normalization through the audio filter (`-af`), not the video filter (`-vf`). Added Python syntax validation to CI.

- UI copy cleanup: updated local-first settings to describe the Termux worker endpoint and clarified that wake-word listening is OFF by default.
