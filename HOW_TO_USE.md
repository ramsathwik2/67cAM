# 67cam — How to Use

A professional log video camera for iPhone. Shoot with cinematic gamma curves, monitor with LUTs/zebras/false color, and export flat log files ready for color grading.

---

## Getting Started

1. Open `OpenLog.xcodeproj` in Xcode 15+
2. Select your iPhone as the run destination (iOS 17.0+ required)
3. Build and run — the app will request camera, microphone, and photo library permissions on first launch
4. Grant all permissions for full functionality

---

## Interface Overview

```
 ┌─────────────────────────────────────┐
 │ 1080p  24fps  S-Log3  HEVC  10-bit │  ← Status bar
 │                              <1GB  │
 ├─────────────────────────────────────┤
 │                                     │
 │      [grid] [zebra] [false]         │  ← Tool buttons
 │      [peaking] [LUT]               │     (left side in landscape)
 │                                     │
 │         ┌─────────────┐             │
 │         │   Camera    │             │
 │         │   Preview   │             │
 │         └─────────────┘             │
 │                                     │
 │  ┌──┐ ┌──┐ ┌──┐   ┌──┐ ┌───────┐  │
 │  │180│ │100│ │56K│  │ ⟳ │ │  REC  │  │  ← Parameter row
 │  │ANG│ │ISO│ │ WB│  │    │ └───────┘  │
 │  └──┘ └──┘ └──┘   └──┘             │
 │ ┌──────┐ ┌───┐ ┌─────┐ ┌───┐ ┌──┐ │
 │ │1080p │ │24 │ │S-Log│ │HEVC│ │16│ │  ← Settings row
 │ │      │ │fps│ │     │ │    │ │:9│ │
 │ └──────┘ └───┘ └─────┘ └───┘ └──┘ │
 └─────────────────────────────────────┘
```

---

## Controls

### Recording

- **REC button** — tap to start recording, tap again to stop
- Red dot appears and elapsed time counter starts during recording
- Video auto-saves to Photos library on stop

### Exposure

| Control | How to use |
|---|---|
| **Shutter Angle** | Tap the angle value (e.g., `180°`) to pick from `45°` / `90°` / `180°` / `270°` / `360°` |
| **ISO** | Tap the ISO value to select `50`–`1600`, or choose "Auto ISO" |
| **White Balance** | Tap the WB value to pick from `3200K`–`10000K` presets |
| **Exposure Bias** | Adjust via slider (controlled from the exposure lock icon) |
| **AE/AF Lock** | Tap the lock icons (🔒) in the settings row to lock/unlock exposure or focus |

Tap anywhere on the viewfinder to focus and expose at that point.

### Gamma Curves

Tap the gamma pill (e.g., `S-Log3`) to choose from:
- **S-Log3** — Sony log curve
- **Apple Log** — Apple log curve
- **LogC3** — ARRI LogC approximation
- **V-Log** — Panasonic V-Log
- **Rec.709** — Standard Rec.709 gamma
- **HLG** — Hybrid Log-Gamma

The selected curve is **baked into the recorded file** (this IS the log encoding).

### LUTs (Look-Up Tables)

1. Tap the cube icon (🧊) in the tool buttons
2. Select a `.cube` file from Files
3. The LUT is applied **only to the preview** — it is NOT baked into the recording
4. Tap the cube icon again (filled) to remove the LUT

### Monitoring Tools

| Tool | Icon | What it does |
|---|---|---|
| **Grid** | Grid icon | Rule-of-thirds overlay |
| **Zebra** | ☀️ | Red stripes on clipped/hot areas (threshold: ~95%) |
| **False Color** | 🎨 | Luminance mapped to color (blue=shadows, red=highlights) |
| **Focus Peaking** | 🔍 | Green edge highlights on in-focus areas |
| **Frame Guide** | Aspect ratio pill | Letterbox masking (16:9, 4:3, 1.85:1, 2.35:1, 2.39:1, 1:1, 9:16) |
| **Horizon Level** | (auto) | Yellow/green level indicator at 35% from top |

### Settings

| Setting | Options |
|---|---|
| **Resolution** | 1080p, 4K |
| **Frame Rate** | 24, 25, 30 fps |
| **Codec** | HEVC 4:2:0, HEVC 10-bit, HEVC 4:4:4, ProRes 422 |
| **Frame Guide** | Off, 16:9, 9:16, 1:1, 4:3, 1.85:1, 2.35:1, 2.39:1 |
| **Audio** | Off, Mono, Stereo (tap to cycle) |
| **Camera** | Front/Back (tap the switch button ⟳) |

---

## Recording Tips

- **10-bit mode** is automatic — the app detects when your iPhone supports 10-bit capture and uses it
- **ProRes** requires an iPhone 13 Pro or later with sufficient storage
- **HEVC 10-bit** uses Main10 profile for better color fidelity
- Minimum **100MB free space** is required to start recording
- Files are saved as `.mov` in the Photos library, then the temp file is deleted automatically

---

## Post-Production

The recorded files are:

- **Gamma-encoded** with your selected curve (not flat raw)
- **Color-tagged** as Rec.709 in the file metadata
- Best imported into **DaVinci Resolve**, **CapCut**, or **Final Cut Pro** for grading

### Recommended workflow

1. Shoot with S-Log3 (or your preferred log curve)
2. Import into your NLE
3. Apply the corresponding LUT or color space transform
4. Grade as needed

---

## Requirements

- iPhone with iOS 17.0+
- Xcode 15+ for building
- arm64 (all modern iPhones)
- Built-in camera (all iPhones)
