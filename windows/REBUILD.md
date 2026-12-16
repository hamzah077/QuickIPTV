# Windows rebuild — summary

Branch: `windows-rebuild` (backup of the previous app: `windows-legacy-backup`). Not merged into `main`.

* Visual reference: the desktop mockup (sidebar, cinematic hero, landscape Continue Watching, 2:3 shelves).
* Behavioral reference: the iOS/iPadOS app on `main` (`ios/URROX`) — there is no `ios-rebuild` branch.
* Framework: WPF kept, presentation rebuilt — see ARCHITECTURE.md.
* Feature list: FEATURE_PARITY.md · Tokens and motion: DESIGN_SYSTEM.md · Build status: BUILD_REPORT.md.

## Run locally
1. `powershell -ExecutionPolicy Bypass -File windows\setup.ps1` (downloads `libmpv-2.dll`)
2. `cd windows\URROX.Desktop` → `dotnet run -c Release`
WebView2 Runtime is preinstalled on Windows 11 (teaser only; without it the hero keeps its artwork).
