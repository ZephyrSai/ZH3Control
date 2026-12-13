# ZH3 Control — Native macOS Menubar App for Fosi Audio ZH3

![ZH3 Control Banner](docs/assets/og-thumbnail.png)

**Live Site & Showcase:** https://zephyrsai.github.io/ZH3Control/ · **Download Release:** https://github.com/ZephyrSai/ZH3Control/releases/latest

A lightweight native SwiftUI / AppKit / CoreAudio macOS menubar controller for the **Fosi Audio ZH3** USB-C DAC & headphone amplifier, exposing **only genuine hardware-supported USB / CoreAudio controls** alongside a zero-microphone **HAL Software DSP Engine** featuring live **AutoEQ**, **iFi XBass+ Analog Sub-Bass Lift**, **Custom Curve**, **eqMac-inspired Room & Soundstage Spatializer**, and **Independent Saved Profiles**.

## Screenshots

| Output & Clocks | Tone, AutoEQ & XBass+ | Spatial & Soundstage | Hardware & Guide |
| :---: | :---: | :---: | :---: |
| ![Output](docs/assets/tab-output.png) | ![Tone and EQ](docs/assets/tab-tone.png) | ![Spatial](docs/assets/tab-spatial.png) | ![Hardware](docs/assets/tab-hardware.png) |

## Hardware Findings (Verified via Live USB & CoreAudio Inspection)

- **USB Identity:** `VID 0x152A : PID 0x889B` (XMOS XU316 + AKM AK4493SEQ, firmware `v1.15`, USB 2.0 High-Speed `480 Mbps`).
- **UAC 2.0 Topology:** Exposes `Clock Source (id=41, Fosi Internal Clock)` with 10 hardware sample rates (`44.1 kHz` – `768 kHz`) and `24-bit` / `32-bit` integer PCM formats (Mixable and Non-Mixable).
- **No USB Volume / Feature Unit:** `Output Terminal (id=20)` connects directly to `Input Terminal (id=2)` with no UAC Feature Unit (`0x06`), and the `0xFF82` HID stub does not bridge MCU controls—so OLED volume (`0–99`), Gain (`L/M/H`), AKM Filters (`1–6`), hardware Bass/Treble, and `PO`/`AUX`/`LO` routing are controlled exclusively on the ZH3 itself (front knob or IR remote).

## Features

- **Output & Hardware Control (`Output` & `Hardware` tabs):**
  - Switch macOS Default & System output directly to `Fosi Audio ZH3` (direct bit-perfect USB when all DSP modules are bypassed).
  - Control hardware sample rate (`44.1 kHz` – `768 kHz`), physical bit depth (`24-bit` / `32-bit` PCM), and Non-Mixable Integer preference synced with Audio MIDI Setup and the DAC OLED display.
  - USB-C hot-plug detection, optional auto-switch on connect, and output-only XMOS keep-alive.
- **Live AutoEQ (`Tone & EQ` tab):**
  - Searches the live `jaakkopasanen/AutoEq` index (8,800+ headphone/IEM profiles) and fetches parametric EQ targets directly from GitHub with zero stale cache.
  - Real-time 12-band parametric equalizer with adjustable compensation strength (`0–150%`) and live combined response graph.
- **iFi XBass+ & Custom Curve (`Tone & EQ` tab):**
  - 64-bit `Double` analog-modeled low-shelf curves matching **iFi ZEN Air XBass+**, **iFi ZEN DAC TrueBass**, **iFi ZEN CAN XBass**, plus a customizable **Custom Curve** (`20 Hz` – `400 Hz` shelf + mid-bass / presence shaping).
  - `10 Hz` subsonic protection HPF, optional **Analog Warmth** (`<110 Hz` harmonic lift), unity-volume calibration, and C1-continuous lookahead peak limiter.
- **eqMac-Inspired Spatial & Stage (`Spatial` tab):**
  - 9 acoustic room presets (`Small Room` through `Cathedral` + `Plate`) driven by a 4-channel Hadamard Feedback Delay Network (FDN) and early reflections with adjustable mix and air damping.
  - Bauer headphone speaker crossfeed, M/S stereo width (`50%` – `160%`), L/R balance, mono downmix, and master gain trim (`-12 dB` to `+6 dB`).
- **Independent Saved Profiles & Persistence:**
  - Save, apply, overwrite, and delete complete sound profiles independently of XBass+ (AutoEQ, XBass+, Custom Curve, and Spatial settings are stored and restored together cleanly).
  - All preferences persist across app restarts, USB reconnects, and output device switches.
- **Zero-Mic Output-Only HAL Bridge (`ZH3Audio.driver`):**
  - Routes macOS audio via an output-only CoreAudio HAL plugin and POSIX shared memory (`/zh3_audio_ring_v2`) with `0` input streams, zero `AVFoundation` linkage, and no macOS Microphone privacy dots.
  - Designed for minimal footprint (`~35 MB` RAM, `0.0%` idle CPU with digital-silence dormant fast-path and lazy UI/buffer allocation).

## Installation (Prebuilt Release)

1. Download `ZH3Control-v1.1.3-macOS-arm64.zip` from the [Releases](https://github.com/ZephyrSai/ZH3Control/releases) page and unzip it.
2. Move `ZH3Control.app` to `/Applications`.
3. If macOS Gatekeeper blocks the first launch on another Mac, clear the quarantine attribute in Terminal:
   ```bash
   xattr -cr /Applications/ZH3Control.app
   ```
4. Launch `ZH3Control.app` from your Applications folder, then open the `Tone & EQ` or `Spatial` tab and click **Install Driver** to install the mic-free `ZH3Audio.driver` HAL plugin (one-time admin prompt).

## Build, Test & Run from Source

Requires macOS 14.0+ and Xcode / Swift 5.10+.

```bash
# Run unit tests
swift test

# Build ZH3Audio.driver (universal arm64 + x86_64) + release ZH3Control.app bundle
./scripts/build_app.sh

# Optional: install mic-free HAL driver via terminal (or click Install inside the app)
./scripts/install_driver.sh

# Launch menubar app
open ZH3Control.app
```
