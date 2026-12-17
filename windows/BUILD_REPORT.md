# Build report

| Check | Result |
|---|---|
| `dotnet restore` + `dotnet build -c Release -r win-x64` on `windows-latest` (workflow `windows-check.yml`) | ✅ succeeded, 0 errors |
| Release exe / installer | not produced (by request) |
| Runtime on a real Windows PC | ❌ not run — this environment has no Windows desktop |
| Real-account IPTV test | ❌ not run (needs approval) |
| Screenshots / visual comparison with the mockup | ❌ not done (no Windows display; uploads not allowed) |

## Needs checking on a real PC
1. First start: old `data.json` loads, accounts appear, passwords migrate (then sign-in still works).
2. Window: Mica, rounded corners, Snap Layouts flyout on the maximize button, maximize/restore, 125–200 % scaling, second monitor.
3. Home vs mockup: hero proportions, text side, toolbar, dots, Continue Watching cards, poster shelves.
4. Teaser: WebView2 starts, YouTube plays muted, fades in, sound button, stops when leaving the page / opening the player.
5. Poster → details animation and back (no flash, poster not duplicated).
6. Player: controls window stays aligned (move, resize, maximize, fullscreen, other monitor), auto-hide, cursor hide,
   volume capsule, panels shrink the video without restarting it, Esc order (menu → panel → fullscreen → close).
7. Single-connection account: start a download, then play → download pauses and resumes after closing the player.
8. Arabic: RTL sidebar and pages, mirrored arrows, player stays left-to-right.
9. Large library (tens of thousands of items): scrolling, search latency, memory.

## Update — bug-fix pass (windows-rebuild)

Compile-verified only (GitHub Actions `windows-check`, Release, win-x64). **Not runtime-verified** — no Windows display here.

| Area | Change | Status |
|---|---|---|
| Style/brush key clash ("Field") that threw on every click | brush renamed `FieldBg` | fixed, from a real `errors.log` |
| White surface before first frame | video surface is a black native rect; attached after the black curtain; removed before it fades out | needs manual check |
| Player states | `PlayState` (Idle…Closing) from real mpv events (start-file, file-loaded, playback-restart, seek, end-file); Pause shown only once playing; spinner + "Connecting/Opening/Buffering" | needs manual check |
| Duplicate play requests | same item ignored while it is still connecting | needs manual check |
| Slow startup | timings written to `%AppData%\URROX\startup.log` (`play[vod] connect+open … metadata … first frame … moving …`, no URLs); GPU shader cache persisted in `%AppData%\URROX\shader-cache` | cause NOT yet confirmed: read the log from a real run |
| Fullscreen clipping | window covers the monitor via `SetWindowPos` in device pixels; controls converted between the player's and the controls window's DPI; relayout on DPI change | needs manual check at 100–200 % and multi-monitor |
| Account details | responsive two-column overview, status badge, expiry highlight, connections bar, refresh | needs manual check |
| Dates/numbers | follow the app language (not Windows regional settings) | needs manual check |
| Contrast | secondary text colours raised in dark and light themes | needs manual check |
| Motion | Windows 11 curves/durations, nav pill, fading hovers, flyouts, drill-in pages | needs manual check |
