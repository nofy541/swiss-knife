<div align="center">
  <img src="knifekwhite.png" alt="Swiss Knife icon" width="120">
  <br><br>
  <h1>Swiss Knife</h1>
  <p><b>The ultimate multi-exploit iOS customization and tweaking toolbox.</b></p>
  <p>iOS 15.0 – 27.3 • 84 Locales • AGPL-3.0</p>
</div>

<p align="center">
  <a href="https://github.com/werpon2k16/swiss-knife/stargazers"><img src="https://img.shields.io/github/stars/werpon2k16/swiss-knife?style=flat&color=333&labelColor=111" alt="Stars"></a>
  <a href="https://github.com/werpon2k16/swiss-knife/releases/latest"><img src="https://img.shields.io/github/v/release/werpon2k16/swiss-knife?style=flat&color=333&labelColor=111" alt="Latest Release"></a>
  <a href="https://t.me/iosfreedom"><img src="https://img.shields.io/badge/Telegram-@iosfreedom-2ea043?style=flat&labelColor=111" alt="Telegram"></a>
</p>

---

## Overview

Swiss Knife is a minimalist, open-source modular iOS customization toolbox designed for iOS 15.0 through 27.3. It unifies ten exploit and container engines into a single native interface, letting you tweak resolutions, passcode themes, wallpapers, fonts, and system resources without a persistent jailbreak.

## Features

- **Resolution Editor**: Live display resolution overrides with stock restore. Inspired by ResSet27 and ResSet16.
- **Passcode Studio**: Interactive button styling and `.passthm` archive assembly.
- **Wallpapers & `.tendies`**: Package deployment with PosterBoard integration.
- **Fonts & hotd0g**: System font swizzling and file writing via AppleEvent daemons.
- **84 Locales**: Instant runtime localization across all supported languages (`L(...)` key resolution).
- **Automated Beta**: Community PRs and forks are verified, compiled, and merged into a weekly pre-release build with automatic in-app Credits generation.

## Supported Engines

| Engine | iOS Range | Purpose |
| :--- | :--- | :--- |
| **hotd0g** | iOS 15.0 – 27.3 | AppleEvent file writer |
| **WorseQuery** | iOS 26.0 – 27.3 | Inode container resolution |
| **Escape** | iOS 26.0 – 27.2 | Sandbox escape primitive |
| **Airlift** | iOS 18.0 – 27.0.1 | Network tunneling & file transfer |
| **BookRestore** | iOS 17.4 – 26.2 | Database injection |
| **PosterRestore** | iOS 16.0 – 26.1 | PosterBoard database injector |
| **DarkSword** | iOS 17.0 – 26.0.1 | Kernel vulnerability utility |
| **SparseRestore** | iOS 17.0 – 18.1 | Backup sparse file injection |
| **KFD** | iOS 16.1.2 – 16.6 | Kernel memory r/w |
| **MacDirtyCow** | iOS 15.0 – 16.1.2 | File race condition overwrite |

## Credits & Thanks

- **Jond-ie / ResSet27** & **sourcelocation / ResSet16** for resolution editor concepts.
- **hotd0g (Simon Münch)** & **forcequitOS** for sandbox escape primitives.
- Community contributors via automatic beta pipelines.

## License

AGPL-3.0-or-later. Created by Werpon ([@iosfreedom](https://t.me/iosfreedom)).
