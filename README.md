<p align="center">
  <img src="native/Assets/AppIcon.png" width="104" alt="">
</p>

<h1 align="center">Nanit Viewer for Mac</h1>

<p align="center">
  Keep the whole room in view and a close-up of the crib beside your work.<br>
  One live stream, two windows, and sound when you want it.
</p>

<p align="center">
  <strong><a href="https://github.com/dpappo/nanit-viewer/releases/latest/download/Nanit-Viewer-macOS-arm64.zip">↓ Download Nanit Viewer for Mac</a></strong><br>
  Apple silicon · macOS 14 Sonoma or later · Includes Python and FFmpeg
</p>

<p align="center">
  <a href="#install">Install</a> · <a href="#picture-in-picture">Picture in Picture</a> · <a href="#privacy">Privacy</a> · <a href="#troubleshooting">Troubleshooting</a> · <a href="https://github.com/dpappo/nanit-viewer/releases">All releases</a>
</p>

![Illustration of the Mac viewer. The main window shows a moonlit landscape, while a floating window zooms in on a sleeping owl.](docs/viewer.svg)

## Install

1. **[Download the Mac app](https://github.com/dpappo/nanit-viewer/releases/latest/download/Nanit-Viewer-macOS-arm64.zip)**. If you’re on the Releases page, choose `Nanit-Viewer-macOS-arm64.zip` under **Assets**. GitHub’s **Source code** downloads are for developers.
2. **Double-click the ZIP** if your browser hasn’t already unpacked it. Drag **Nanit Viewer** into **Applications** and open it.
3. **Sign in** with a Nanit account that has access to your camera. Enter a verification code if prompted, then choose **Start Live View**. Allow a few seconds for the video to buffer.
4. **Click the speaker** to listen. Sound starts muted. Click the gear to change the connection or sign out.

> **First launch**<br>
> The current build is ad hoc signed and hasn’t been notarized by Apple. If macOS says it can’t verify the developer, first confirm you trust the download. After trying to open the app, go to **System Settings → Privacy & Security → Open Anyway**. See [Apple’s guide to opening downloaded apps](https://support.apple.com/en-us/102445). Stop if macOS reports malware or a damaged app.

To check your Mac, open ** → About This Mac**. A chip name beginning with **Apple M** means you have Apple silicon. The downloadable build is for these Macs.

## Zoom in Live View

Start Live View and **double-click** the part of the image you want to see at 2×. Pinch or use the slider above the video to zoom from 1× to 6×. Drag the video to pan. Click the zoom value or double-click again to see the whole room.

## Picture in Picture

Press **⇧⌘P** during Live View to open a floating window that stays above your work. Use the same zoom gestures or move the pointer over the video to reveal the slider. Drag the top handle to move the window or a corner to resize it. Click **×** to close it and keep Live View playing.

The app remembers each window’s zoom and position in the video separately. Zoom is digital, so the camera stays put. Both windows share playback and audio. Use **Stop Live View** to end the stream.

Move the pointer over Live View to pause, adjust the volume, or enter full screen. When your Mac wakes, the app tries to reconnect an active stream. Paused video stays paused, and a stopped stream stays off.

**Mac shortcuts** &nbsp; <kbd>⌘ L</kbd> Start or stop &nbsp; · &nbsp; <kbd>⇧ ⌘ M</kbd> Toggle audio &nbsp; · &nbsp; <kbd>⇧ ⌘ P</kbd> Toggle Picture in Picture

## How the camera connects

Leave **Settings → Connection** on **Automatic** to try Wi-Fi first. The label above the video shows the connection you’re actually using. Changing modes reconnects Live View.

| Mode | Where the video travels |
| --- | --- |
| **Automatic** | Tries the local network, then switches to Nanit’s cloud if Wi-Fi fails or stalls. |
| **Wi-Fi Only** | The camera sends video directly to the Mac. Both need to be on the same local network. |
| **Cloud** | The Mac receives video through Nanit’s servers. Try this if Wi-Fi takes too long. |

Every mode needs internet access for Nanit sign-in and camera control. This independent project has no affiliation with Nanit. It provides live video and audio only. It has no recording library, alerts, breathing monitoring, or sleep reports.

### Watch in a browser

With the Mac app open, visit **<http://127.0.0.1:8765> on the same Mac**. The browser and app share the session. To watch on a second Mac, install the app there and sign in separately.

In browsers that support Document Picture-in-Picture, the video moves into a floating window with zoom and pan. Other browsers may offer standard video Picture in Picture. For browser-only use from source, quit the app, run `./start.command` after setup, and press **Control-C** to stop the service.

## Privacy

- **Sign-in** uses Nanit’s API. The viewer saves rotating session tokens in an owner-only file, without saving your password. **Settings → Sign Out** stops playback and deletes that file. Quitting alone keeps you signed in.
- **Playback** uses a short on-disk video and audio buffer. Stop and normal shutdown clear it. A crash can leave segments behind until the next stream starts.
- **Local access** is shared by clients on this Mac. The viewer listens on `127.0.0.1:8765` and has no separate browser password. Use a trusted Mac. Never forward this port or put the viewer behind a public tunnel.
- **Private files** live in `~/Library/Application Support/Nanit Viewer/` for the downloaded app or `.local/` for a source build. Keep both folders private. They can contain tokens, receiver keys, and playable camera footage.

If you report an issue, share the macOS version, connection mode, and a redacted error. Leave out camera screenshots, names, IDs, status responses, and process listings. Cloud playback can put a token-bearing stream URL in FFmpeg’s command line.

## Troubleshooting

| What you see | What to try |
| --- | --- |
| **Cloud** while Automatic is selected | Wi-Fi timed out. You can keep watching. For direct playback, check local network permission and try **Wi-Fi Only**. |
| **Connection interrupted** | Confirm the camera is online, close extra viewers, and choose **Reconnect**. Try **Cloud** if it persists. |
| **The local viewer service stopped** | Quit other copies and stop any browser-only service with **Control-C**, then click **Try Again**. |
| **No sound** | Click the speaker or press **⇧⌘M**, then check your Mac’s output volume. |

<details>
<summary><strong>What has been tested?</strong></summary>

On one camera and an account without a paid plan, both Wi-Fi and cloud delivered 1920×1080 H.264 video with AAC audio. The browser played both. The native app played cloud video after Wi-Fi timed out. Direct Wi-Fi reception in the native app remains unconfirmed.

These observations are specific to that setup. Other accounts, firmware, real verification-code challenges, and long-running session renewal may behave differently. See the [device tests and protocol notes](docs/protocol.md).

</details>

<details>
<summary><strong>Build from source, test, or contribute</strong></summary>

You’ll need Xcode Command Line Tools, [uv](https://formulae.brew.sh/formula/uv), [FFmpeg](https://formulae.brew.sh/formula/ffmpeg), and Python 3.12 or later. With Homebrew and the command line tools installed, run the following in Terminal.

```sh
git clone https://github.com/dpappo/nanit-viewer.git
cd nanit-viewer
brew install uv ffmpeg
./setup.command
open "build/Nanit Viewer.app"
```

The development app points to this checkout and its `.venv`. Rerun setup after moving the folder. For a portable ZIP, follow the [release guide](docs/releasing.md).

```sh
./scripts/check.sh
```

This runs the Python service tests and native readiness, recovery, and framing checks without a camera. Include a regression test with fixes and use synthetic media for playback changes.

The [SwiftUI and AVKit frontend](native/) and [browser viewer](nanit_viewer/static/) share a [Python service](nanit_viewer/app.py). The [media bridge](nanit_viewer/media.py) uses FFmpeg to convert the selected stream to a short local HLS playlist. The Wi-Fi receiver tries TCP ports 1935–1938 on `en0`.

Dependencies are locked in [uv.lock](uv.lock). Thanks to [aionanit](https://github.com/wealthystudent/ha-nanit/tree/86af96e13e3ecdce206c127ac091e570a2584f12/packages/aionanit) ([MIT license](vendor/aionanit/LICENSE)), [hls.js](nanit_viewer/static/hls.LICENSE), and [FFmpeg](https://ffmpeg.org/). The app bundle includes the FFmpeg source, build script, and LGPL license under `Contents/Resources/ThirdParty`.

</details>

## License

Nanit Viewer is open source under the [MIT License](LICENSE). You’re welcome to fork the project, add features, and submit pull requests. Third-party components retain their own licenses.
