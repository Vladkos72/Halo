# Halo — Spotlight for Windows

A premium, macOS-Spotlight-style launcher for Windows, built in pure **PowerShell + WPF** (no dependencies, no installation needed). Press **Alt + Space** anywhere and a liquid-glass search window glides in.

![hotkey](https://img.shields.io/badge/hotkey-Alt%20%2B%20Space-blue) ![platform](https://img.shields.io/badge/platform-Windows%2010%2F11-0078D6) ![deps](https://img.shields.io/badge/dependencies-none-success)

## ✨ Features

- 🚀 **App launcher** — every app from the Start menu (Win32 **and** Store/UWP), with real icons
- 📁 **File search** — finds documents, photos, music… via the Windows Search index
- ⚙️ **Settings pages** — type `bluetooth`, `wi-fi`, `display`, `night light`… to jump straight into Windows Settings
- 👤 **Contacts / email** — search your Windows contacts; Enter opens a new email (`mailto:`)
- 🔮 **Fuzzy search & abbreviations** — `vsc` → Visual Studio Code, `chr` → Chrome, typo tolerance
- ⭐ **Recommendations** — usage-ranked, learns what you open most
- 📌 **Pinned favourites** — `Ctrl + P` pins an app to the top (persists)
- 🧮 **Calculator on steroids** — math, units (`100 km to mil`, `2 GB to MB`), percentages (`20% of 1500`), dates (`today + 30 days`), temperatures
- ⏱️ **Time calculator** — `90 min to h`, `3 days in hours`, `2h 30m + 45min`, `1:30 + 2:45`, `17:45 - 9:30`, `1h 20m * 3`, `now + 90 min` (English and Czech units)
- 🔍 **Preview panel** (**Tab** shows / hides it, off by default) — the selected result is previewed on the right: big app icons, real Explorer thumbnails for files, details (version, size, dates, location), full text for definitions / translations / clipboard
- 💱 **Live currency** — `100 usd`, `50 eur to czk`
- 🪙 **Crypto** — `btc`, `eth`, … &nbsp; 📈 **Stocks** — `aapl`, `tsla`, …
- 🌤️ **Weather** — `weather london`
- 🌍 **Translator** — `tr hello to cs`
- 📖 **Dictionary** — `def serendipity`
- 📋 **Clipboard history** — `clip` (RAM-only, this session)
- 🌐 **Web search providers** — Google / YouTube / Wikipedia, plus prefixes `yt`, `wiki`, `gh`, `maps`, `ddg`
- 🎛️ **Settings panel** — tray → **Settings…** (or type `halo settings`): customize the placeholder text and toggle every search source
- 🎨 **Clean glass design** — opens as just a capsule search bar with four round glass buttons (**Apps / Files / Notes / Clipboard**, also **Ctrl+1…4**). Start typing and the capsule flows into a card with category chips, inline completion (**→** accepts it) and a soft selection highlight. Vibrancy glass (blurred snapshot of what's behind it; follows Windows *Transparency effects*), light/dark theme (`"Theme": "auto" | "light" | "dark"` in `config.json`), DPI-sharp
- 🫧 **Liquid motion** — spring physics for the open pop, the capsule ↔ card morph and the buttons merging into / emerging from the bar

## 📝 Notes

Plain Markdown files in `Documents\Halo Notes` (change it in Settings) — open them anywhere, OneDrive keeps them backed up.

**From the Halo search box**

| Type | Does |
|------|------|
| `n buy milk #shopping` + **Enter** | saves a note instantly (**Ctrl+Enter** saves and opens it) |
| `notes` | all notes, newest first |
| `#work` | notes with that tag |
| any text | matching notes appear with a preview; **Ctrl+P** pins, **Ctrl+Shift+C** copies |

**Notes window** — **Ctrl+Alt+N** anywhere, or tray → Notes…

- List with search, sorting (Edited / Created / A–Z), tag chips (tags = `#hashtags` in the text) and pinned notes on top
- Editor with autosave, smart lists (Enter continues `-`, `1.`, `- [ ]`), **Ctrl+B / I / K**, **Ctrl+L** checkbox, **Ctrl+Enter** tick, **Tab** indent
- **Preview** (**Ctrl+Shift+V**): formatted view with clickable checkboxes and links
- **Copy**: text, Markdown, or *with formatting* (pastes styled into Word / Outlook / Gmail)
- **Share**: Windows share sheet (Nearby Share, Mail, WhatsApp, Teams…), as a file, or by email
- **Export**: `.md`, `.txt`, `.html`, PDF / print, or all notes as `.zip`
- **Delete** goes to the Recycle Bin, with **Undo**

## ⚡ Performance

- Hot paths (app ranking, shell icons/thumbnails, launching, backdrop capture) are compiled C# — a search takes ~5 ms
- Online lookups share one small runspace pool; the Windows Search query only runs once typing pauses
- Bounded caches (24 MB image LRU) and idle clean-up: ~3 MB in Task Manager while Halo sits unused
- Animations only move GPU bitmaps: the morph animates a clip, and the soft shadow is rendered once and stretched as a 9-slice, so frames stay even (≈13 ms)
- Set `HALO_PERF=1` before starting Halo to log frame and search timings to `perf.log`
- For automated checks, `HALO_AUTOTEST=<path to .ps1>` is dot-sourced after start-up, so a test script can drive Halo from the inside (no synthetic keystrokes)

## ⌨️ Shortcuts

| Key | Action |
|-----|--------|
| **Alt + Space** | Open / close Halo |
| **↑ / ↓** | Navigate results |
| **Enter** | Launch / copy selected |
| **→** | Accept the inline completion |
| **Tab** | Show / hide the preview panel |
| **Ctrl + 1…4** | Apps / Files / Notes / Clipboard |
| **Backspace** (empty box) | Leave the category |
| **Ctrl + P** | Pin / unpin selected app |
| **Esc** | Clear text → leave category → close |

## 📦 Install

1. Clone or download this repo to a folder.
2. Run the installer (creates a Startup shortcut and launches Halo):

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\Install.ps1
   ```

3. Press **Alt + Space**. Halo auto-starts with Windows from now on.

Tray icon → right-click for **Open / Reload apps / Quit**.

## 🛠️ Files

| File | Purpose |
|------|---------|
| `Spotlight.ps1` | Main script — all logic + UI |
| `Notes.ps1` | Notes: storage, search integration, notes window (loaded by Spotlight.ps1) |
| `Spotlight.vbs` | Silent launcher (no console window) |
| `Install.ps1` | Adds autostart shortcut and launches |

Run `Spotlight.ps1 -SelfTest` to validate everything without starting the UI.

## ⚙️ Requirements

- Windows 10 / 11
- Windows PowerShell 5.1 (built in)
- Internet connection for live data (currency, weather, translate, crypto, stocks, dictionary)

---

Built with ❤️ for the Asus ZenBook 14.
