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
- 💱 **Live currency** — `100 usd`, `50 eur to czk`
- 🪙 **Crypto** — `btc`, `eth`, … &nbsp; 📈 **Stocks** — `aapl`, `tsla`, …
- 🌤️ **Weather** — `weather london`
- 🌍 **Translator** — `tr hello to cs`
- 📖 **Dictionary** — `def serendipity`
- 📋 **Clipboard history** — `clip` (RAM-only, this session)
- 🌐 **Web search providers** — Google / YouTube / Wikipedia, plus prefixes `yt`, `wiki`, `gh`, `maps`, `ddg`
- 🎛️ **Settings panel** — tray → **Settings…** (or type `halo settings`): customize the placeholder text and toggle every search source
- 🎨 **Liquid-glass design** — translucent light theme, DPI-sharp, smooth fade + spring open animation

## ⌨️ Shortcuts

| Key | Action |
|-----|--------|
| **Alt + Space** | Open / close Halo |
| **↑ / ↓** | Navigate results |
| **Enter** | Launch / copy selected |
| **Ctrl + P** | Pin / unpin selected app |
| **Esc** | Close |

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
| `Spotlight.vbs` | Silent launcher (no console window) |
| `Install.ps1` | Adds autostart shortcut and launches |

Run `Spotlight.ps1 -SelfTest` to validate everything without starting the UI.

## ⚙️ Requirements

- Windows 10 / 11
- Windows PowerShell 5.1 (built in)
- Internet connection for live data (currency, weather, translate, crypto, stocks, dictionary)

---

Built with ❤️ for the Asus ZenBook 14.
