# KeyGo local releases

## Versioning policy

- The current stable baseline is `v2.1.4` (`2.1.4+6129`; arm64 APK versionCode `8129`).
- The next stable release must be `v2.1.5`, followed by sequential patch releases.
- Unapproved test builds use sequential `v0.0.x` preview names and do not receive Git tags or GitHub Releases.
- Android build numbers always increase across previews and stable releases. The latest preview before this release is `0.0.27+6096`; `v2.0.3` uses `2.0.3+6097`.
- The Flutter version, APK filename, release record, and Git tag must use the same version: for example, `releases/KeyGo-v2.0.1-arm64-v8a.apk` and `v2.0.1`.
- Every release gets a new APK and Git tag. Existing release APKs and tags must not be overwritten or moved.

| Version | APK | Notes |
| --- | --- | --- |
| v2.1.4 | `release/KeyGo-v2.1.4-arm64-v8a.apk` | Rebuilds the UI on the GPL-3 prism_ui library in FlClash's style (home, settings, template library), centers the search bar, shows platform app icons bare, adds the thin KEYGO wordmark to the home title and About page, and replaces the launcher icon with an adaptive blue magnifier over Keygo. Relicensed under GPL-3.0. Flutter analysis and 60 tests passed; verified on Android emulator. Not verified on a real device. |
| v2.1.3 | `releases/KeyGo-v2.1.3-arm64-v8a.apk` | Makes the model picker appear immediately after model discovery completes and uses DeepSeek as the default AI API address. Flutter analysis and tests passed; verified on Android emulator. Wireless-device verification was explicitly skipped. |
| v2.1.2 | `releases/KeyGo-v2.1.2-arm64-v8a.apk` | Adds the About KeyGo update flow with GitHub Release checking, route selection, SHA-256 verification, download and installation handoff; improves AI conversation layout, Markdown rendering, model persistence and dropdowns; refines platform ordering and fixes AI conversation SQLite shutdown races. Flutter static analysis and 60 tests passed; verified on Android emulator. |
| v2.0.3 | `releases/KeyGo-v2.0.3-arm64-v8a.apk` | Adds AI model first-token testing, real-time AI settings saving, AI input/loading refinements, cancellable/limited concurrent tests, stream timeout protection, safer custom-app detection, and bounded icon caches. |
| v2.0.2 | `releases/KeyGo-v2.0.2-arm64-v8a.apk` | Adds the platform template library, installed-app filtering, configuration backup/import, Android share and process-text entry points, and AI conversation history. |
| v2.0.0 | `releases/KeyGo-v2.0.0-arm64-v8a.apk` | Current stable release with rounded neutral UI, cancellable AI web search, platform diagnostics, multiple search profiles, and corrected route keyboard focus. |
| v1.19.1 | `releases/KeyGo-v1.19.1-arm64-v8a.apk` | Places ChatGPT last and disabled by default; makes platform names single-line and enabled switches green. |
| v1.19.0 | `releases/KeyGo-v1.19.0-arm64-v8a.apk` | Adds ChatGPT, per-platform enable switches, hidden package IDs, and refined configuration list alignment. |
| v1.18.0 | `releases/KeyGo-v1.18.0-arm64-v8a.apk` | Adds an “Other” section in Settings with links to the KeyGo GitHub project and author email. |
| v1.17.1 | `releases/KeyGo-v1.17.1-移除卡片模式版.apk` | Removes the card-grid display option; only compact grid and action list remain. |
| v1.17.0 | `releases/KeyGo-v1.17.0-平台卡片排序版.apk` | Moves “Add platform” into a matching final list card and adds visible drag handles for ordering platforms. |
| v1.16.1 | `releases/KeyGo-v1.16.1-深色模式修复版.apk` | Restores real dark-mode surfaces, borders, text, sheets, and settings while preserving the exact pure-white light mode. |
| v1.16.0 | `releases/KeyGo-v1.16.0-命令面板重构版.apk` | Rebuilds the home screen as a command-style search interface, with visible theme pills and action-list affordances. |
| v1.15.0 | `releases/KeyGo-v1.15.0-Shadcn组件版.apk` | Adds shadcn UI input primitives and a unified Lucide icon set for the search and settings experience. |
| v1.14.0 | `releases/KeyGo-v1.14.0-FlyClash风格版.apk` | Redesigns home, action list, settings, and configuration cards into a clean, compact desktop-style visual language. |
| v1.13.0 | `releases/KeyGo-v1.13.0-系统自动图标版.apk` | Launcher icon now follows the Android system light/dark mode automatically; manual icon selection is removed. |
| v1.12.1 | `releases/KeyGo-v1.12.1-强制纯白修复版.apk` | Explicitly sets the home, canvas, app bars, dialogs, and sheets to pure white. |
| v1.12.0 | `releases/KeyGo-v1.12.0-图标切换版.apk` | Makes the white icon default and adds in-app switching between white and black launcher icons. |
| v1.11.0 | `releases/KeyGo-v1.11.0-新包名版.apk` | Changes the Android package name to `com.pangtou.keygo`; this installs as a new app alongside the old package. |
| v1.10.3 | `releases/KeyGo-v1.10.3-纯白设置与位置修复版.apk` | Makes Settings and Search Configuration explicitly white and moves the action panel down to avoid clipping the first row. |
| v1.10.2 | `releases/KeyGo-v1.10.2-中性纯白修复版.apk` | Locks light mode to neutral white and gray values, removing inherited cool color tint. |
| v1.10.1 | `releases/KeyGo-v1.10.1-紧凑动作列表版.apk` | Compacts each action row, icon, typography, dividers, and spacing. |
| v1.10.0 | `releases/KeyGo-v1.10.0-纯白界面版.apk` | Removes the default-count header and uses a pure white home and settings interface. |
| v1.9.2 | `releases/KeyGo-v1.9.2-严格动作列表风格版.apk` | Closely matches the supplied action-list layout: top-aligned default count, one white action panel with dividers, and an overlapping bottom search field. |
| v1.9.1 | `releases/KeyGo-v1.9.1-黑底字标版.apk` | Uses a black launcher icon background with white Key/G lettering while retaining the blue y/o design. |
| v1.9.0 | `releases/KeyGo-v1.9.0-动作列表与新图标版.apk` | Makes the action list the default search layout and replaces the launcher icon with the KeyGo wordmark. |
| v1.8.0 | `releases/KeyGo-v1.8.0-透明毛玻璃浅色版.apk` | Refines light mode into a neutral transparent glass style without gradients or extra colors. |
| v1.7.4 | `releases/KeyGo-v1.7.4-键盘滚动与紧凑列表版.apk` | Makes the platform area scrollable while the keyboard remains open and compacts the list layout. |
| v1.7.3 | `releases/KeyGo-v1.7.3-设置栏优化版.apk` | Settings returns and saves platform configuration correctly without a completion button. |
| v1.7.2 | `releases/KeyGo-v1.7.2-设置栏优化版.apk` | Removes the redundant Settings completion button and tightens the back-title spacing. |
| v1.7.1 | `releases/KeyGo-v1.7.1-更名版.apk` | Renames the app from Seekly to KeyGo. |
| v1.7.0 | `releases/Seekly-v1.7.0-展示方式与设置重构版.apk` | Fixes oversized platform cards and adds card-grid, compact-grid, and list display modes with a redesigned settings UI. |
| v1.6.0 | `releases/Seekly-v1.6.0-搜索配置管理版.apk` | Adds a unified Search Configuration page: all platforms can now be added, edited, deleted, and reordered. |
| v1.5.2 | `releases/Seekly-v1.5.2-主题单行修复版.apk` | Ensures every theme option stays on one line on narrow screens. |
| v1.5.1 | `releases/Seekly-v1.5.1-主题与图标修复版.apk` | Adds system/light/dark theme selection and refines native app icon presentation. |
| v1.5.0 | `releases/Seekly-v1.5.0-自定义平台版.apk` | Adds platform settings, persistent user-added search platforms, and native icons from installed apps. |
| v1.4.0 | `releases/Seekly-v1.4.0-透明图标版.apk` | Transparent chalk-style launcher icon; app name Seekly; search history and automatic keyboard included. |

Git tags mark the exact source code used to build each release.
