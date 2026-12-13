# Koe Loop

<img src="Japanese%20Shadowing/Japanese%20Shadowing/ResourcesAssets.xcassets/AppIcon.appiconset/KoeLoop.png" alt="Koe Loop app icon" width="88" />

Koe Loop is a native iOS app for Japanese shadowing. Pick a dialogue, listen to the reference if you like, record at your own pace, then review your take and save the attempt. The app supports English and Japanese, with Vietnamese translations where supplied by the lesson API.

## Run

Open [Japanese Shadowing.xcodeproj](Japanese%20Shadowing/Japanese%20Shadowing.xcodeproj) in **Xcode 27.2**, select the **Japanese Shadowing** scheme, and run **Debug** on iOS 18 or later. Allow microphone access to record. Saved attempts appear in **Progress**.

Debug uses the configured development API over HTTP. Release requires an HTTPS endpoint set via the `SHADOWING_API_BASE_URL` build setting.

## Practice flow

1. Choose a dialogue in **Lessons**, or continue with the next playable dialogue.
2. Optionally listen to the reference. Tap **Start speaking** to stop playback and record only your microphone input. Record at your own pace and tap **Stop recording** when you finish.
3. Review opens silently. Play **Reference audio** or **Your recording** separately. Tap **Complete** to save the attempt, or **Try again** to record another take.
4. Open **Progress** to review your history and weekly activity. Practice time measures recording duration.

**Settings** controls the interface language, appearance, and reference audio cache.

## Architecture

- **UI** uses feature-based MVVM with SwiftUI and Observation.
- **Lessons** uses URLSession to fetch the course catalog and dialogue details from a separately maintained backend.
- **Practice** uses AVFoundation to play a timed clip or capture an independent AAC take. Reference audio loads only when requested, and recording works without it. A disk cache reuses reference audio across dialogues that share a track. Offline playback requires the lesson details to already be loaded.
- **Progress** stores completion history locally in Core Data. Recordings are temporary and stay on the device.

### Lesson API

| Request | Purpose |
| --- | --- |
| `GET /api/v1/courses/{courseSlug}/lessons` | Load the lesson catalog. |
| `GET /api/v1/lessons/{id}` | Load dialogue text, translations, clip timing, and audio URLs. |

The reference cache shares downloads for the same audio URL. It protects files in use by the player and defers their removal until playback releases them. Lesson details are fetched from the API, so opening a lesson from a fresh launch needs connectivity.

## Verification

Run **Product → Test** in Xcode, or use the same command as CI with an iOS 26.4 iPhone simulator installed.

```sh
bash scripts/verify-ios.sh
```

The script checks Swift formatting, builds Debug, runs tests, and builds Release. GitHub Actions runs lint on pull requests and pushes to `main`. The build and test job requires a macOS runner labeled `xcode-27-2` and `IOS_RUNNER_ENABLED=true`.

### Device check

On an iPhone, try the full Listen → Speak → Review → Complete flow, then verify the saved attempt in **Progress**. Confirm that starting a recording stops reference playback, and that the take can outlast the reference clip. Check audio interruptions and route changes on hardware.
