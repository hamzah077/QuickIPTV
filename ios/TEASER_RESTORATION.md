# TEASER_RESTORATION — cinematic hero teaser

Goal: bring back the legacy URROX hero teaser (`0ee06e5`: `Shell.swift` ParallaxPoster/HeroTrailer/HeroShade/
PadSideShade/TitleBlur, `Trailer.swift`) inside the new architecture, without copying the old interface and while
respecting the video provider's rules.

## What came back
- **Integrated artwork → video reveal**: the teaser sits under the hero shading and above the art; it is invisible until
  YouTube reports *playing*, then fades in (0.6 s). On end/failure the art fades back (0.45 s) and the hero advances.
- **Ken Burns** on the art of the current page (×1.1 over 9 s, easeOut). Off with Reduce Motion.
- **Teaser-first candidates with fallback**: official teaser → official trailer → other teasers/trailers (TMDB, all
  languages) → the server's own trailer field. A video that refuses embedding is marked failed for the session and the
  next candidate is tried; if none is left the artwork stays (no black box, no error).
- **Prewarm & caching**: the web engine + IFrame API script are warmed once (`MediaCoordinator.prewarm`); candidate
  lists are cached per title; the next page's candidates are prepared in the background; TMDB responses keep their
  own cache.
- **Mute** — starts muted; the choice is now persisted (`heroMuted`). **Captions** — `heroCC` (on by default), Arabic
  track preferred in Arabic UI, toggled from the toolbar while a teaser plays and from Settings ▸ Trailer Captions.
- **Adaptive shading**: iPhone — light top shade, real blur under the title, bottom shade that turns teaser-grey
  (#1C1C1E) while video plays (1.2 s). iPad — title-side shade that becomes grey + blur during the teaser.
- **Lifecycle**: one global teaser (`MediaCoordinator.activeOwner`). It stops on: paging, scrolling > 50 % of the hero
  away, tab change / navigation (onDisappear), opening details, background, any IPTV playback (full-screen, PiP or
  inline), and Settings ▸ Play Trailers Automatically off.

## Compliance decisions
- YouTube IFrame API only (supported player API). No DOM manipulation, no CSS hiding of YouTube UI, no cropping or
  zooming to push the provider's title/branding off-frame, no stream extraction.
- Because the video may not be cropped, it is shown **only where the hero is a true 16:9 frame** — iPad / wide windows,
  where the hero and the detail header are now sized 16:9 — so the player fills the frame at its native size with no
  visible boundary.
- **iPhone portrait** (Dec 16, owner request: teasers on every page): the hero keeps the original tall key-art design;
  the teaser plays at its native 16:9 size across the full width right under the page header, over the art, with the
  original grey shading below it. Nothing is cropped or covered.
- Home, Movies and Series now use the original design (`Features/Home/TVHome.swift`), so the teaser runs on all three.
- Provider restrictions (embedding disabled, region blocks) are honoured: such a video is skipped, never worked around.

## Files
`Features/Home/HeroCarousel.swift`, `Services/Trailer/MediaCoordinator.swift`, `Services/Trailer/YouTubeTrailerView.swift`,
`Features/Details/DetailScreen.swift` (header teaser), `Features/Home/HomeScreen.swift` (toolbar controls),
`Features/Settings/SettingsScreen.swift` (captions toggle), `DesignSystem/Components/LayoutMetrics.swift` (16:9 hero).
