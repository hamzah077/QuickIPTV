# MOTION_REFERENCE — URROX Player (iOS)

Source: `ScreenRecording_12-15-2026_23-40-38_1_2.mp4` (1320×2868, 120 fps, 45.3 s), analysed frame by frame
(contact sheets at 1/120 s around every transition). Times are recording time; positions are fractions of screen height.
All values live in code in `DesignSystem/Animations/Motion.swift` and `Player/Controls/PlayerContinueWatching.swift`
(`PlayerCWLayout`). Every animation falls back to a 0.25 s fade (or none) with **Reduce Motion**.

## Home
| Element | Measured | Implementation |
|---|---|---|
| Hero | full-bleed portrait key art ≈ 70 % of the screen; “Home” title top-left over it; mute + avatar top-right | `HomeScreen` toolbar: leading title (white over art → label colour past the hero), trailing `TeaserToolbarControls` + profile |
| Hero content | logo, meta, tagline, white Play/Resume capsule + circle button, page dots, then Continue Watching shelf | `HeroCarousel.HeroPage` |
| Black hero frames | protected teaser video (not capturable) | teaser reveal model below |
| Tab bar | stays visible on Home and Details | system TabView |

## Hero teaser (legacy code, restored)
| Step | Legacy value | Now |
|---|---|---|
| Settle after paging | 300 ms | `settle()` sleep 300 ms |
| Ken Burns | ×1.0→1.1, easeOut 9 s, only current page | `HeroPage.zoom` |
| Reveal | only after YouTube reports *playing*, smooth 0.6 s | `Motion.teaserReveal` |
| Hide / end | smooth 0.4–0.54 s, then advance page | `Motion.teaserHide`, `endTeaser(advance:)` |
| Rotation without teaser | 7 s, smooth 0.5 s page change | `settle()` |
| Shading cross-fade | easeInOut 1.2 s (HeroShade / PadSideShade) | `HeroShading`, `Motion.heroShade` |
| Scroll away | stop when > 50 % of hero above the screen, smooth 0.45 s | `onGeometryChange` → `endTeaser` |
| Pull-down | art scales from its bottom edge by pull distance | `visualEffect` scale anchor `.bottom` |
| Parallax | art moves at ½ speed, dims to −0.35 | `visualEffect` offset/brightness |

## Poster → Details
| Moment | Measured |
|---|---|
| Tap | 3.77 s |
| Zoom fills screen | 4.03 s (≈ 0.26 s) |
| Black page with back button while loading | ≈ 0.75 s |
| Content fades in | 4.78 → 5.03 s (0.25 s) → `Motion.contentReveal` |
| Back | interactive edge swipe, back button labelled “Home”; scroll/shelf/hero state preserved (NavigationStack keeps the root alive) |
Implementation: `navigationTransition(.zoom)` + `matchedTransitionSource` (`zoomSource`/`zoomDestination`).

## Details
Glass back (top-left); download + share glass group (top-right); logo, meta, Play capsule with inline progress and
remaining time, circle buttons, 2-line description with MORE, badges, seasons/episodes, trailers, bonus. Teaser behind
the header only where it is a true 16:9 frame (iPad).

## Player open / close
| Moment | Measured | Implementation |
|---|---|---|
| Tap Play | 7.15 s | — |
| Black cover slides up from the bottom edge | complete 7.38 s (≈ 0.22–0.25 s) | `AppRoot` overlay `.offset(y: screen+80)` transition, `Motion.playerPresent` (spring 0.32 s, no bounce) |
| Black while preparing | ≈ 0.75 s | spinner over black |
| Controls appear | 8.12 s with spinner; chips by 8.5 s | `Motion.chrome` |
| Close | slides back down | same transition reversed (`Motion.playerPresent`) |

## Player chrome (portrait)
Top: ✕ circle · glass group [PiP | AirPlay | Share] · mute circle.
Centre: −10 · large play/pause · +10 (no background disc).
Bottom: episode line (small) · **show title ›** · “…” circle · thin scrubber with elapsed / −remaining · chips
(Continue Watching, Episodes, Next Episode, Channels, Back to Live, Info).

## Continue Watching inside the player (highest priority)
| Element | Closed | Open | Timing |
|---|---|---|---|
| Picture centre | 0.50 | **0.27** | tap 14.61 s → settled 14.86–14.93 s ≈ 0.25–0.30 s |
| Transport centre | ≈ 0.51 | ≈ 0.27 (rides with the picture) | same spring |
| Chip row top | ≈ 0.94 | **≈ 0.44–0.45**; selected chip becomes a white capsule | matched geometry |
| Title + scrubber | visible | fade out | same |
| List | — | starts ≈ 0.49; rows: thumbnail, title, “Next · S1, E2” / “Continue · S2, E1 · 19m left”, “…” menu, thin separators | rises from the bottom |
`Motion.playerTray` = spring 0.30 s, bounce 0.06. The `VideoSurface` is never re-created: it is only translated
(`offset`), so playback never restarts or flashes. While open: controls don't auto-hide, edge drags/double-tap are
disabled, tapping the picture folds the list back.

## Continue Watching (landscape, 24–30 s)
Controls on one edge, a horizontal shelf of large landscape thumbnails above the chips
(`ContinueWatchingShelf`, height 0.36 of the screen); transport hidden while the shelf is open.

## iPad
Same rules; hero/detail headers become 16:9 so the teaser fills them; Continue Watching uses the list in portrait,
the shelf in landscape.
