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
