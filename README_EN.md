# EyeBreak (`eye-break`)

[🌐 Studio & More Demos · buzhoustudio.com](https://buzhoustudio.com) · [🇨🇳 简体中文文档](README.md) · [🚀 3-Minute Quickstart](#-quickstart) · [🔗 Obsidian & AI Activity Log Integration](#obsidian--ai-agent-activity-log-integration) · [🧪 Automated Regression Tests](#️-project-structure--regression-suite)

`macOS 13.0+ Universal (arm64 + x86_64)` · `Swift 5 Single-File Zero Dependencies` · `100% Local & Zero Privacy Permissions` · `MIT License`

> **Most break-reminder apps get uninstalled within three days—not because people don't care about their eyes, but because rigid wall-clock timers keep ticking while you're away, interrupt flow abruptly without capturing your mental context, and force an all-or-nothing choice between unskippable lockouts and infinite snoozing.**

<img src="assets/app-icon.png" alt="EyeBreak App Icon" width="96" align="right" />

`eye-break` is a **single-file, zero-dependency, zero-permission native macOS menu-bar utility** (`Cocoa` + `IOKit`) combining accurate **active-input break reminders** with **frictionless Markdown work/rest time-block logging**.

Living quietly in your macOS menu bar as a blinking cat icon with minutes remaining, it counts **only actual keyboard/mouse active screen time**: brief pauses continue seamlessly, absences reaching 3 minutes automatically roll back provisional elapsed time and pause the countdown, and continuous absences across idle, screen lock, or display sleep reaching 15 minutes are recognized as a **Natural Break**. Before each break (or upon returning from a long absence), you jot down one quick line—or tap quick activity pills—and `eye-break` writes clean plain-text Markdown tables alongside an interactive 24-hour timeline.

---

## 📖 What You Get

> 🎬 **Want to explore more demos and open-source tools from our studio? Visit [buzhoustudio.com](https://buzhoustudio.com).**

All previews below are rendered directly offscreen from real AppKit controls via [`tests/render-previews.swift`](tests/render-previews.swift):

### 1. Due-Time Prompt: Offload Your Working Context in 3 Seconds Before Resting
Jot down what you just worked on in the left editor (or let local AI coding agents prefill it automatically via JSONL), check off Today's Plan items on the right, or defer briefly using a **decreasing skip allowance**.

![Due-Time Work Log Prompt](assets/preview-due-record.png)

| 2. Welcome Back: Quick Activity Pills + Custom Editable Input Box | 3. Break Countdown: 48 Non-Repeating Gentle Prompts + Decreasing Skip Pills |
| :---: | :---: |
| ![Welcome Back Natural Break Prompt](assets/preview-welcome-back.png) | ![Fullscreen Break Countdown Overlay](assets/preview-break-countdown.png) |

---

## 🛡️ Why `eye-break` Feels Different in Daily Use

1. **Provisional Idle Rollback (`ActivityMeter`)**: Short pauses (`< 3 min`) are credited once you resume typing/moving the mouse. Once idle reaches your pause threshold (`3 min` default), the entire provisional 3-minute window is **rolled back cleanly**—zero lost countdown minutes and zero inflated screen-time stats.
2. **Cross-Sleep Continuous Absence & Draft Preservation**: Pre-sleep idle time seamlessly chains into screen lock and display sleep (ignoring notification dark-wakes without real HID input). Leaving with `< 3 min` left holds at a pending state instead of popping up prematurely on an empty desk; leaving for `>= 15 min` even *after* the due-time record overlay has opened preserves your typed draft and checked plan items while transitioning smoothly to the **Welcome Back** prompt.
3. **Decreasing Skip Budget (`5 → 4 → 3 → 2 → 1 min`)**: Gives you breathing room to finish a critical thought while shrinking each snooze interval and visually depleting the 5 sage-green pills until a real break is taken.
4. **Unified Active-Duration Accounting & 24h Editable Timeline**: Both the prompt headline and your Markdown work-block table record **true active screen minutes** (excluding mid-block idle pauses and popup wait time). Click **Today's Stats (`今日统计`)** in the menu bar to inspect or edit time blocks on a 24-hour visual timeline.
5. **Zero macOS Privacy Permissions Required**: Reads `HIDIdleTime` nanoseconds directly from `IOKit` (`IOHIDSystem`)—no Accessibility, Input Monitoring, or Screen Recording permissions, zero keystroke logging, and zero network calls.

---

## 🚀 Quickstart

### Requirements
- **macOS 13.0 (Ventura) or later** (Universal binary supporting both Apple Silicon `arm64` and Intel `x86_64`).
- **Xcode Command Line Tools** (`xcode-select --install`) when building from source.

### Build & Install from Source

Download or clone this repository, then run from the project root:

```bash
chmod +x build.sh install.sh

# Compile universal binary, run 45 built-in self-tests, install to /Applications, and launch
bash build.sh --restart
```

To package a prebuilt `.zip` bundle (with `install.sh`) for another Mac without developer tools:

```bash
bash build.sh --zip
# Creates ~/Desktop/护眼休息-安装包.zip
```

---

### Obsidian & AI Agent Activity Log Integration

1. **Direct Markdown & JSON Mirroring to Obsidian**:
   Open the menu-bar cat icon → **Settings… (`设置…`)** → **Records Directory (`记录保存目录`)** and pick any folder inside your Obsidian vault (or pass `--records-dir "~/Documents/Obsidian/WorkLogs"` to `--init`). Daily work-block Markdown tables and `eye-stats/` JSON summaries will be written directly there.
2. **Automatic Work-Log Prefill from Local AI Agents (`activity-diary/*.jsonl`)**:
   Append single-line UTF-8 JSON events from your Git hooks or local AI coding assistant hooks (Claude Code, Codex, Cursor) into `<records-or-app-support-dir>/activity-diary/YYYY-MM-DD.jsonl`:
   ```json
   {"time":"2026-12-30T14:05:12+08:00","type":"event","source":"Claude Code","summary":"Refactored ActivityMeter provisional rollback & added boundary tests"}
   ```
   When the break prompt opens, `eye-break` automatically deduplicates and prefills your activity lines for that exact work block in milliseconds.

---

## 🛠️ Project Structure & Regression Suite

All 45 unit self-tests and 4 isolated AppKit + virtual-clock regression suites run offscreen in temporary `/tmp` directories without flashing fullscreen windows or touching real user data:

```bash
# Run built-in 45 unit self-tests
/Applications/护眼休息.app/Contents/MacOS/EyeBreak --selftest

# Run all 4 isolated AppKit & virtual-clock regression suites
python3 tests/run-regression.py
```

## License

Open-sourced by [Buzhou Studio (buzhoustudio.com)](https://buzhoustudio.com) under the [MIT License](LICENSE).
