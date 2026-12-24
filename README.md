# Portview

Play a PS5, PS4 or another HDMI source on your computer through a USB capture card. Portview shows the picture in a window or full screen and sends the selected audio input to your default sound output. The preview runs locally without saving a recording.

[Download the latest release](https://github.com/x2-dev7/Portview/releases/latest)

![Portview on macOS with the UGREEN 15389 selected for both inputs](docs/portview-macos.png)

## Choose your download

| Platform | Release asset | Requirements |
| --- | --- | --- |
| macOS 14 or newer | `Portview-macOS-universal.zip` | Intel or Apple silicon. Native Swift app with AVFoundation. |
| Windows x64 | `Portview-Windows-x64.zip` | Rust launcher, FFmpeg with DirectShow and FFplay. |
| Linux x86-64 | `Portview-Linux-x86_64.tar.gz` | Rust launcher, X11 or Wayland desktop with OpenGL, FFmpeg with V4L2 and ALSA, and FFplay. |

The Windows and Linux packages require **both** `ffmpeg` and `ffplay`. Install them on your PATH or put the executables and their required libraries beside Portview. The Rust launcher opens a separate FFplay window for the live picture.

- **macOS** — Unzip and open Portview. The app is ad hoc signed. If Gatekeeper blocks the download, build it locally using the instructions below.
- **Windows** — Install a [Windows FFmpeg build](https://www.gyan.dev/ffmpeg/builds/) including FFplay. Extract the Portview ZIP and run `portview.exe`.
- **Linux** — On Debian or Ubuntu, run `sudo apt install ffmpeg`. Extract the archive and run `./portview` inside the extracted folder.

## Update Portview

Close the preview and quit Portview. Download the package for your platform from the [latest release](https://github.com/x2-dev7/Portview/releases/latest) and replace your old app or executable. On Windows and Linux, keep any FFmpeg and FFplay files you placed beside the executable.

## Connect and play

1. Connect the console's **HDMI OUT** to the card's **HDMI IN**. Plug the card into a USB data port on your computer.
2. Turn on the console. Open Portview and select the card under **Video input**. Choose its USB audio device under **Audio input**. Some cards use different names for the two inputs.
3. Click **Start preview**. Allow camera and microphone access if prompted. On Linux, your user needs access to the selected video and audio devices.
4. Use **F** in the preview to toggle full screen. Stop the preview before switching inputs. After reconnecting a card, click **Refresh** if needed.

| Control | macOS | Windows and Linux player |
| --- | --- | --- |
| Full screen | F or double-click | F or double-click |
| Mute | M | M |
| Volume | Slider | 9 / 0 or the launcher's initial volume slider |
| Exit full screen and keep playing | Esc or F | F |
| Stop | Stop preview | Esc, Q or Stop preview |

## Troubleshooting

**Black picture on PlayStation** — For gameplay capture, turn off **Enable HDCP** under **Settings → System → HDMI** on PS5 or **Settings → System** on PS4. Protected media apps may require turning it back on. Check the HDMI cable and try 1080p SDR with 120 Hz disabled. See [PlayStation capture setup](https://help.elgato.com/hc/en-us/articles/360040482032-HDCP-and-Elgato-Capture-devices).

**No sound** — Choose the card's audio input, set the console to HDMI audio and Linear PCM, and check the computer's default output. Disconnect headphones from the controller if the console is routing all audio there.

**Preview will not start** — Close other apps using the card. In the Rust launcher, start with **Device default** and **No audio**, then select the card's audio input. On Linux, some cards expose a second metadata-only video node. Try the other node. If ALSA reports the input is busy, release it in the application or sound server using it.

**Low frame rate** — Try a direct USB 3 connection. On Windows and Linux, try 720p at 60 fps or 1080p at 30 fps. Available modes and latency depend on the card, USB link and driver.

## Build from source

Clone the repository and run the appropriate commands from its root.

### macOS

Install the Xcode Command Line Tools, then run

```sh
./macos/build.sh
open macos/build/Portview.app
```

The build script compiles both Mac architectures and signs the app locally.

### Windows and Linux

Install a current stable Rust toolchain and the platform's native linker. Install FFmpeg and FFplay for playback. Run

```sh
cd desktop
cargo test --locked
cargo build --release --locked
```

The executable is in `desktop/target/release/`. Device discovery and command construction are covered by unit tests. For a live check, confirm that moving the console selection changes the picture, check menu sounds, press **F** twice and **M** twice, then close and reopen the preview.

## Contributors

- [x2-dev7](https://github.com/x2-dev7) — project owner and hardware testing
- OpenAI Codex — macOS app, Rust port, tests and documentation
