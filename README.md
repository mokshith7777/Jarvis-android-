# JARVIS PRO

**An Android-first personal AI assistant built for voice interaction, configurable AI services, and user-directed workflows.**

JARVIS PRO brings conversational AI, productivity tools, and selected Android integrations into one Flutter-based application, with native Android components for device capabilities. The project is designed around user-initiated actions, visible permissions, and configurable service connections.

> **Project status:** Experimental software. A successful CI build does not establish production readiness, security certification, or compatibility with every device. Review the permissions and security notes before installing.

---

## Overview

JARVIS PRO is a personal assistant platform with a Flutter interface and native Android integrations. It can connect to compatible AI services, manage local productivity data, and expose selected workflows through an authenticated Telegram chat bridge.

The application is intended to keep configuration and device-sensitive actions under the user's control. Feature availability depends on the Android version, hardware, permissions, provider configuration, and any optional companion worker.

## Highlights

- **AI assistant:** Conversational interface with configurable hosted AI providers and compatible local model endpoints.
- **Voice interaction:** Speech input and text-to-speech, subject to device support and granted permissions.
- **Productivity:** Local tasks, reminders, and related assistant workflows.
- **Google services:** Google Sign-In through Firebase Authentication, with Google Calendar access requested separately when the user chooses to connect Calendar.
- **Telegram bridge:** A private, owner-authorized chat interface for interacting with the on-device JARVIS agent. Sensitive device setup and permissions remain on the Android device.
- **AI video generation:** An in-app workspace that can submit jobs to a separately configured GPU worker, monitor progress, and handle generated video output. The currently documented worker path uses AnimateDiff text-to-video; Stable Video Diffusion image conditioning is not yet integrated into the Android UI.
- **Optional local tools:** A Termux companion worker for supported local integrations.

## Latest release

**Version:** `3.5.0+350`  
**Release:** [JARVIS PRO v3.5.0](https://github.com/mokshith7777/Jarvis-android-/releases/tag/v3.5.0)  
**All releases:** [GitHub Releases](https://github.com/mokshith7777/Jarvis-android-/releases)

The v3.5.0 release notes cover Firebase identity and Google Calendar integration, including separate Calendar authorization, event refresh and creation flows, account disconnect handling, and preservation of local tasks and reminders.

The published v3.5.0 asset is an **ARM64-only ZIP archive**. Extract the archive and locate the APK inside before installing. Check the device's ABI compatibility before using this build. Do not assume a workflow artifact or an unsigned/debug build is equivalent to a published release.

## Feature notes

| Area | Current scope |
|---|---|
| AI providers | Configurable provider connections and compatible local endpoints |
| Voice | Speech input and text-to-speech |
| Productivity | Local tasks and reminders |
| Google integration | Firebase Google Sign-In and separately requested Calendar access |
| Telegram | Private owner-authorized chat bridge |
| Video generation | AnimateDiff text-to-video through a separately configured GPU worker |
| Local worker | Optional Termux-based integrations |

Some capabilities require external accounts, provider credentials, network access, or a separately running worker. Free GPU capacity and third-party service availability are not guaranteed.

## Installation

1. Open the [v3.5.0 release page](https://github.com/mokshith7777/Jarvis-android-/releases/tag/v3.5.0).
2. Download the ARM64 ZIP asset.
3. Extract the archive and identify the APK.
4. Confirm that the device supports ARM64 and that the APK comes from this repository's release page.
5. Review the requested permissions and install only if you are comfortable with the access required by the features you intend to use.

If Android reports that the installed application cannot be updated, check the package identity and signing certificate. Android only permits an in-place update when the signing identity is compatible with the installed application.

## Privacy and permissions

Depending on enabled features, JARVIS may request access to the microphone, camera, contacts, SMS, notifications, accessibility services, overlays, storage, app visibility, usage access, or Shizuku. These permissions are sensitive and should be granted only when a feature you intend to use requires them.

- Keep optional integrations disabled until needed.
- Review each permission prompt and the data a workflow may access.
- Review the privacy terms of any AI provider or external service you connect.
- Do not submit passwords, API keys, private messages, financial information, or other confidential data to experimental builds or untrusted providers.
- Disconnect accounts and revoke permissions when you stop using an integration.

## Security and project maturity

See [SECURITY.md](SECURITY.md) for the documented review scope, known risks, mitigations, and responsible reporting guidance.

The security document describes a repository/source/configuration review—not a penetration test, independent security audit, device certification, or guarantee that the application is free of vulnerabilities. It records open items involving local-worker authentication, SSRF/DNS-rebinding defenses, broad Android permissions, cleartext networking, and production hardening. Review those limitations before using sensitive accounts or data.

## Development

### Requirements

- Flutter SDK compatible with the constraints in `pubspec.yaml`
- Java 17
- Android SDK and build tools
- Python 3 for supported worker checks

### Common checks

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

The Android CI workflows are maintained in [`.github/workflows`](.github/workflows). A passing build verifies the checks performed by that workflow; it does not replace real-device testing or a security review.

## Project documentation

- [Changelog](CHANGELOG.md)
- [Architecture](docs/ARCHITECTURE.md)
- [Security report](SECURITY.md)
- [Telegram setup and troubleshooting](docs/TELEGRAM_SETUP.md)
- [GitHub Actions](https://github.com/mokshith7777/Jarvis-android-/actions)
- [Issues and bug reports](https://github.com/mokshith7777/Jarvis-android-/issues)

## Contributing

Bug reports and focused improvements are welcome. Before opening an issue, check the existing documentation and avoid including credentials, personal information, private messages, screenshots containing sensitive data, or signing material.

## License

JARVIS PRO is distributed under the [MIT License](LICENSE).
