# BragiMint

<p align="center">
  <img src="assets/images/Logos/1024.png" width="128" alt="BragiMint Logo">
</p>

<p align="center">
  <b>A cross-platform desktop audio management tool for batch renaming, tag & cover management, online metadata/lyrics, and audio transcoding</b>
</p>

<p align="center">
  <b>English</b> | <a href="docs/README/README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <a href="https://github.com/ChuwuYo/BragiMint/releases/latest"><img src="https://img.shields.io/github/v/release/ChuwuYo/BragiMint" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue" alt="License: MIT"></a>
  <img src="https://img.shields.io/badge/Platform-Windows%20%7C%20Linux-blue" alt="Platform: Windows | Linux">
  <img src="https://img.shields.io/badge/Flutter-%3E%3D3.38.6-blue" alt="Flutter &gt;= 3.38.6">
</p>

---

## Introduction

**BragiMint** is a desktop app (Windows & Linux x64) built with Flutter for tidying a local music library: metadata-based batch renaming, tag and cover editing, on-demand online metadata and lyrics matching, and FFmpeg-powered transcoding, all in one Material 3 interface.

## Preview

<table>
  <tr>
    <td align="center" width="50%">
      <img src="assets/images/previews/en_home.png" alt="BragiMint home page (light mode) with naming-pattern bar"><br>
      <sub>Home (Light Mode)</sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/images/previews/en_trans.png" alt="BragiMint transcode page (light mode) with format, preset, and concurrency controls"><br>
      <sub>Transcode (Light Mode)</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="assets/images/previews/en_ly.png" alt="BragiMint lyrics page (light mode) with save target, output format, and translation layout"><br>
      <sub>Lyrics (Light Mode)</sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/images/previews/en_setting.png" alt="BragiMint settings page (dark mode) showing appearance options"><br>
      <sub>Settings (Dark Mode)</sub>
    </td>
  </tr>
</table>

## Features

*   **Batch renaming**: custom templates (`{artist}`, `{albumArtist}`, `{title}`, `{album}`, `{track}`, `{index}`) with multi-artist splitting rules
*   **Tags & covers**: edit tags per track; manage embedded and sidecar covers (replace, export, compress, remove); match metadata and covers online from multiple public sources
*   **Lyrics**: multi-source matching and manual search; LRC (line, enhanced, verbatim) and TTML output with translation layouts; embedded or sidecar saving, offline editing with offset shifting, and batch Embedded ↔ Sidecar conversion
*   **Transcoding**: downsampling-only conversion (no upsampling) to FLAC, WAV, ALAC, or MP3, with smart skip rules, concurrent queues, and cancel/retry

## Supported Formats

*   **Audio**: MP3, FLAC, WAV, M4A/AAC, OGG/Opus, WMA, WavPack (`.wv`), DSD (`.dsf`, `.dff`)
*   **Lyrics**: `.lrc`, `.ttml`
*   **Cover images**: JPEG, PNG, BMP, GIF, TIFF, WebP

## Download & Use

### Windows

Download from [GitHub Releases](https://github.com/ChuwuYo/BragiMint/releases/latest) (or the [rolling nightly pre-release](https://github.com/ChuwuYo/BragiMint/releases/tag/nightly)):

*   **Installer (`*-windows-x64-setup.exe`, recommended)**: supports English and Simplified Chinese, defaults to per-user install (`%LOCALAPPDATA%\Programs\BragiMint`, no admin required) with optional desktop shortcut and clean uninstall/upgrade. Because the installer is unsigned, if Windows SmartScreen warns, click **More info → Run anyway**. In-place upgrades preserve your settings; uninstalling removes app settings, logs, and app-local FFmpeg files under `%LOCALAPPDATA%\BragiMint` for the account running the uninstaller (FFmpeg on system `PATH` is untouched).
*   **Portable (`*-windows-x64.zip`)**: extract and run `bragimint.exe` (no installer required).

Transcoding (and WebP cover compression) needs `ffmpeg.exe` and `ffprobe.exe`. If both `ffmpeg.exe` and `ffprobe.exe` are already on your `PATH`, nothing else is required. Otherwise the transcoding page tells you what is missing and links to the download page and the folder to put the two files in.

### Linux x64

Download from [GitHub Releases](https://github.com/ChuwuYo/BragiMint/releases/latest) (or the [rolling nightly pre-release](https://github.com/ChuwuYo/BragiMint/releases/tag/nightly)):

*   **`.deb`**: `sudo apt install ./BragiMint-linux-x64-*.deb` (package `Version` retains the Flutter build number so newer builds upgrade cleanly via `apt`; recommends `ffmpeg`)
*   **`.AppImage`**: `chmod +x BragiMint-linux-x64-*.AppImage` and run (requires `libfuse2`, or `libfuse2t64` on Ubuntu 24.04+; fallback: `--appimage-extract-and-run`)
*   **`.tar.gz`**: extract and run `BragiMint/bragimint`

FFmpeg is **not bundled** on either Windows or Linux. It is required for transcoding and cover compression (on Linux, all cover compression requires FFmpeg; on Windows, only WebP cover compression uses it). On Linux, install `ffmpeg` via your package manager (for example `sudo apt install ffmpeg`), or place `ffmpeg` and `ffprobe` in the FFmpeg folder / configure custom paths in Settings.

Optional runtime packages: `fontconfig` (for listing system fonts) and `libc-gconv-modules-extra` (for decoding legacy GB18030/GBK lyrics via `iconv`).

To remove personal settings, logs, and app-local FFmpeg files after uninstalling on Linux (`.deb` removal only deletes system files per Debian policy):

```bash
rm -rf ~/.config/BragiMint ~/.local/share/BragiMint ~/.local/state/BragiMint
```

## Getting Started

Requires Flutter ≥3.38.6.

*   **Windows**: Visual Studio C++ tools (Windows desktop).
*   **Linux**: `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `libstdc++-12-dev` (plus `fontconfig` and `xdg-utils` at runtime).

```bash
git clone https://github.com/ChuwuYo/BragiMint.git
cd BragiMint
flutter pub get
flutter run -d windows   # or: flutter run -d linux
```

Release build (Windows — see the header of [build.ps1](build.ps1) for all options):

```powershell
.\build.ps1 -Version "<version>" -PackageZip -PackageInstaller
```

Linux packaging (after `flutter build linux --release`, see [packaging/linux/package.sh](packaging/linux/package.sh)):

```bash
packaging/linux/package.sh build/linux/x64/release/bundle dist "<version>" linux-x64
```

Contributors: please read [AGENTS.md](AGENTS.md) for architecture rules and the required checks (`dart format .`, `flutter analyze`, `flutter test`).

## Acknowledgements

Online community lyric/metadata/artwork datasets and protocol/format compatibility conventions rely on or reference these open-source projects:

*   **[AMLL-TTML-DB](https://github.com/amll-dev/amll-ttml-db)** — Open-source community TTML synced lyric repository
*   **[LRCLIB](https://lrclib.net/)** ([tranxuanthang/lrclib](https://github.com/tranxuanthang/lrclib)) — Open community synced lyric database and public API
*   **[MusicBrainz](https://musicbrainz.org/)** & **[Cover Art Archive](https://coverartarchive.org/)** — Open community music encyclopedia and cover art archive
*   **[LDDC](https://github.com/chenmozhijin/LDDC)** — Reference for QRC 3DES decryption bit layout
*   **[WXRIW/QQMusicDecoder](https://github.com/WXRIW/QQMusicDecoder)** — Reference for QRC decryption tables and key schedule details
*   **[163MusicLyrics](https://github.com/jitwxs/163MusicLyrics)** & **[MusicPlayer2](https://github.com/zhongyang219/MusicPlayer2)** — Reference for translation line formatting conventions

## Disclaimer

*   **Third-Party Platforms & Copyright**: Third-party music platforms and public metadata endpoints (NetEase Cloud Music, QQ Music, Kugou Music, Kuwo Music, Migu Music, Qianqian Music, JOOX, iTunes Search API, Deezer Public API) and all lyric, translation, cover artwork, and metadata copyrights belong strictly to their respective authors, rights holders, and service providers. BragiMint has no official affiliation with any of these platforms. Lyrics, translations, metadata, and cover artwork shown in the app are retrieved from the public online endpoints above at your request and are created and provided by their respective authors and platforms — not produced by BragiMint — and are only written to your local files on request.
*   **No Hosting & Intended Use**: BragiMint acts solely as a local client querying public endpoints on demand. It does not host, store on any server, mirror, or redistribute any copyrighted lyrics, cover artwork, or music content. All online features are intended strictly for personal learning and managing audio files you locally own—commercial use, bulk scraping, or redistribution of retrieved third-party copyrighted content is prohibited (the [MIT License](LICENSE) below applies only to BragiMint's own source code).
*   **Warranty & Takedown**: Provided "AS IS" without any warranty regarding third-party API availability or accuracy. If any rights holder or upstream maintainer believes an integration infringes on their rights, please open an issue on GitHub and it will be addressed or removed promptly.

## License

[MIT License](LICENSE)

Copyright © 2026 ChuwuYo. All rights reserved.

> **Author's Note (No Claude):** While this repository remains under the standard MIT License for ecosystem compatibility—and the license governs legal permissions—existing open-source licenses do not explicitly address AI scraping or training. To state the author's personal stance clearly: Anthropic and its products (including Claude, Claude Code, and ClaudeBot) are not welcome to scrape, train on, or use this codebase.
