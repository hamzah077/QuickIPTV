# URROX for Windows — Architecture (rebuild, branch `windows-rebuild`)

## Framework decision: modern WPF (kept), not WinUI 3

| Need | WinUI 3 / Windows App SDK | WPF (.NET 8) |
|---|---|---|
| libmpv video with GPU decode | No supported host for mpv's `wid`; would need SwapChainPanel + mpv render API + D3D11 interop (new, untested path) | Proven: native child window (`HwndHost`) + `vo=gpu-next`, `gpu-api=d3d11`, `hwdec=auto-safe` |
| Distribution | Needs the Windows App Runtime (or self-contained, much larger) | Single exe + .NET 8 Desktop Runtime (current release flow) |
| Mica / rounded corners / Snap Layouts | Native | Available through DWM attributes + `WM_NCHITTEST` (implemented) |
| Overlays on video | Same airspace limits for a native child | Solved with an owned transparent controls window |

WinUI 3 would have meant rewriting the one part that already works reliably (playback) on an unverified path.
WPF was kept and the presentation layer was rebuilt from scratch.

## Layout of the code

```
windows/URROX.Desktop/
  App.cs                 entry point (Program.Main), resources, error guard
  Shell/                 MainWindow (title bar, sidebar, navigation stacks, fullscreen), View base, Transitions
  Ui/                    design system: Styles.xaml, Theme (tokens), Ds (builders), Motion, Lists (VPage, Shelf), Cards, Img
  Features/              Home/Movies/Series (HomeView + Hero), Teaser, GridView (See All), DetailsView, SearchView,
                         LiveView, GuideView, LibraryViews (Favorites/History/Downloads), AccountViews, SettingsView, Play
  Playback/              PlayerView (session, panels, keys), Chrome (controls window), SeekBar
  Services/              Store (data.json), Xtream (+ ServerCodes, RequestGate, failover), Catalog, Tmdb, Guide (XMLTV),
                         Downloads, Connections, Sync, Backup, Secure (DPAPI), Loc (EN/AR), SearchNorm, Diag
  Native/                Mpv (P/Invoke), MpvHost (HwndHost), Dwm (Mica, corners, dark caption)
```

* **Navigation:** one stack per sidebar section. Views are created once and hidden, never rebuilt, so scroll offsets,
  hero selection and shelf positions survive. Back / Esc / mouse back button pop the stack.
* **State:** services are static singletons (as before); views subscribe to `Store.Changed`, `Downloads.Changed`,
  `Guide.Loaded`, `Theme.Changed`, `Loc.Changed`. A DI container was not introduced: the app has one window and one
  process-wide data store, and every service already had a single instance. This is a deliberate simplification.
* **Long pages** (`VPage`) are virtualized `ListBox`es of lazily built blocks (pixel scrolling, eased wheel).

## Playback

* One `PlayerView` = one mpv instance, presented in the main window (`PlayerLayer`). Episode / channel / Continue
  Watching switches use `loadfile replace` on the same instance; fullscreen and the panel layout only resize it.
* Controls are drawn in `Chrome`, an owned, non-activating, transparent window placed over the player in device pixels
  (exact at any DPI / monitor). Keyboard stays with the main window.
* Panels (Continue Watching, Episodes, Channels): the same video surface animates to the top 56 %, the shelf appears
  below it — no second player, no mini-player.

## Server protection

* `RequestGate`: at most 2 API requests at once, 120 ms gap, global pause on HTTP 429 `Retry-After`.
* Auth errors (`AuthException`) are never retried and never fail over.
* Failover: each alternate address is tried once (API and playback), then it stops.
* `Connections`: playback holds the connection; downloads pause and resume from the same byte afterwards.
* mpv keeps its single sustained HTTP stream (no change to the streaming path). Nothing is pre-opened.
* Browsing, search and category covers use only the local library + TMDB cache. Account info is refreshed at most once a day.
