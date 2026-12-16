# URROX GPT — independent iOS/iPadOS rebuild

Baseline: main commit 95850ef3bfa7e35fa3586d5d23e347f73ac43863 (not ios-rebuild).
Destination: branch gptbuild, folder gptbuild/. Independent bundle com.urrox.gptbuild.
No changes to main, ios-rebuild, original ios, Android or Windows.
No publishing, IPA, screenshots, recordings or live IPTV testing.

## Source audit and architecture
Original source contains 24 Swift files in ios/URROX plus TourTests. The biggest UI files are
ContentViews, PlayerViews and Shell. Models and Xtream are separated service contracts; Store
manages catalog, accounts, progress and favorites. MPVStream now implements PersistentStream
and ConnGate; it is not the old 1 MB request implementation. PlayerController, MPVEngine and
MPVOptions implement native AVPlayer and MPV. The new UI must not depend on the old monolithic
views. Reuse reliable backend contracts where appropriate and isolate platform side effects.

## Feature parity ledger (implementation is not runtime verification)
| Area | Original source | GPT status |
|---|---|---|
| Account sign-in, server code 111 | Models, Xtream, App, Store | Initial single-account UI, serial login and Keychain |
| Multi-account, account details, imports | AccountDetails, ContentViews, Store | Pending |
| Catalog, categories, local cache | Xtream, Store, CategoryBrowser | Initial serial refresh and account-scoped disk cache |
| Home and hero | Shell, Theme | Initial independent artwork hero and shelves; actual backdrop/logo and teaser pending |
| Movies, series, seasons, details | ContentViews, TMDB | Initial independent details with server metadata and episode cards |
| Search, newest category poster | Shell, ContentViews | Initial local index, movie/series results and category cards; channel search and recent search pending |
| Navigation | App, Shell | Native adaptive tabs and poster zoom; scroll and gesture runtime validation pending |
| Favorites | Store, ContentViews | Initial local favorites |
| History, resume, Continue Watching | Store, WatchPanel | Pending |
| Live TV, EPG, reminders | LiveViews, Epg, ChannelLogos | Initial list only; playback, EPG and mapping pending |
| AVPlayer, MPV, automatic, persistent stream | PlayerController, MPVEngine, MPVOptions, MPVStream | MPVKit exact pin configured; playback integration pending |
| Player controls, PiP, AirPlay, seek, tracks, speed, inline iPad | PlayerViews, PlayerController | Pending |
| Player Continue Watching geometry and top speaker slider | user requirements | Pending |
| Teaser lifecycle, captions, prewarm, visual behavior | Trailer, Shell, TMDB | Pending; provider-compliant playback required |
| Downloads, offline | Downloads | Pending |
| Sync, backup, restore | Sync, Backup, Store | Pending |
| Localization, appearance, accessibility | App, Theme, Localizable.xcstrings | Basic language/appearance settings; full translations and accessibility audit pending |
| Update management | Update, Store | Pending |

## Verification
This first implementation is a foundation and initial browsing experience, not a complete IPTV player.
Compile workflow: .github/workflows/gptbuild.yml, branch gptbuild only, unsigned generic simulator build.
No device launch, no live account access, no UI QA or visual artifacts authorized.
Compile result must be read from Actions before claiming success.

## Second pass
- First compile run 49829086835 failed in SearchScreen.swift; the tail-only log omitted the actual diagnostic. Split the large view into smaller typed subviews and changed CI to surface all compiler errors.
- Reused main's MPV engine, options and persistent streaming transport, removed time-based bypass of the connection gate and premature gate release on close. Added independent playback controller, AVPlayer/MPV selection, basic controls, anchored native volume slider, local history, resume shelf, portrait/landscape Continue Watching and swipe-down dismissal. Automatic initially selects by format; no speculative engine fallback. AVPlayer internal HTTP connection counts are not exposed; runtime validation pending. Live and VOD playback, engine transitions, orientation and exact visual behavior are unverified. PiP, complete tracks, EPG, downloads, sync/backup, teaser and full localization remain pending.
- No live IPTV calls or UI tests were executed. Second compile pending.

## Third pass: artwork, track menu and authorized live QA
- Fixed the missing PlaybackSession environment in HeroCard. Added reused TMDB metadata service and size-aware cached images; hero backdrop/title logo and detail cast; teaser link is provider-hosted, not the requested integrated cinematic autoplay yet.
- Added audio/subtitle selection controls, playback session identity and debug-only QA instrumentation. Release build does not contain the launch harness. No secret values are committed.
- Added XCTest target and one opt-in [gptqa] workflow, compiles first, then uses existing repository secrets for actual simulator login/catalog/details and three sequential engine checks on iPhone and iPad, with same-session Continue Watching and volume UI. Failures abort further device/account requests. Only fixed text markers are emitted; local xcresult and raw logs are removed, nothing uploaded. Test does not yet cover all original features.
- Owner authorized real test account use in this turn. Runtime results pending; cannot claim completion until actual workflow passes. Additional feature parity gaps remain as above.

## Owner update — static review only
The owner revoked simulator/account testing authorization. The workflow now runs syntax parsing only, with no simulator boot, no XCTest, no secret injection and no IPTV requests. Superseding workflow uses the same concurrency group with cancellation enabled. Previous QA workflow run 49831408339 was queued when the change was requested; cancellation must be verified from Actions. Debug QA harness is not executed.

## Fourth pass — source changes only
- Unified local search now indexes live channels, includes account-scoped recent queries, hides tab chrome while focused, and uses cached newest-content artwork when available.
- Added XMLTV guide core adapted from main, live category selection, current-program display, guide-source editing and manual channel mapping. Original XMLTV parser and matching rules retained; guide account scoping remains a review item.
- Added history page and credential-free local JSON backup/merge of history and favorites; cross-platform restore of playback URLs and full settings/sync compatibility still need verification.
- Hardened API credential path encoding, cache policy, cancellation checks and malformed catalog handling. Disabled loading/saving persistent media edge-cache records until redirect credential persistence can be redesigned.
- No account/simulator testing. Static syntax review only; no claim of SDK compilation, visual equivalence, or complete parity. Downloads, multiple accounts, full Cloudflare sync, integrated teaser, PiP and complete localization remain pending.

## Fifth pass — accounts and offline media (static only)
- Keychain account collection with migration of the initial single-account record, saved-account switching, addition, sign-out and confirmed removal. Catalog, history, favorites and search history stay account scoped; XMLTV sources and mapping now scoped to account too.
- Added one main-actor media lease shared by playback and downloads, retained through stop/cancellation. New download center uses one foreground transfer, explicit cancellation, response and size checks, protected local files, account-scoped listing and offline playback. No automatic retry or IPTV request is made by the build workflow. Background transfers, pause/resume byte recovery, and provider restrictions are not yet validated or implemented; only single-file VOD is accepted.
- Added downloads UI, movie/episode actions and sidebar navigation. Existing account data remains in the independent bundle. Static source review is not an SDK type-check or functional test.

## Sixth pass — sync and localization (static only)
- Implemented an opt-in client for the existing Cloudflare v1 history/favorites schema and v3 account identity, timestamp merges, history deletion tombstones and per-account preference. No backend changes, no real sync requests or account test. Media URLs and guide URLs are deliberately omitted; old clients that require a full history stream URL may need an explicit compatibility update, and EPG cross-device sync remains pending. Default off until enabled by the app user.
- Added English-source / Arabic localization catalog for common screens and errors. Dynamic content, older Arabic-only server errors and some computed labels still require localization review. This is not a complete RTL visual verification.

## Device-only experimental IPA
Owner explicitly requested an IPA with a different package ID for testing. Experimental identifier: com.urrox.gptbuild.test, display name URROX GPT Test. This changes only gptbuild; its Keychain service is also isolated. The workflow builds Release for arm64 iphoneos and packages Payload/URROXGPT.app as an unsigned IPA plus SHA-256, as a workflow artifact (not a published release). Requires signing for device installation. No simulator, XCTest, account secrets or live network test. Build and packaging remain unverified until Actions succeeds. Added fit/fill and finite media-time safeguards; removed an unresolved legacy HeroTrailer dependency and YouTube search scraping. Integrated cinematic teaser autoplay, PiP and resumable background downloads are still incomplete.

## Device test follow-up
Added AVPlayer-only native PiP using the existing player layer, explicit controls and delegate lifecycle (no new stream). MPV PiP is not implemented. Save progress when backgrounded, avoid failed-session history writes, constrain the in-player shelf to its available height, improve cancelled swipe restoration and avoid hero rotation while playback/background is active. TMDB cache keys now include content name to reduce cross-library ID collisions. Device build workflow no longer cancels an in-progress build when a newer commit is pushed. No simulator or live account use. These changes have not been SDK type-checked or tested on a device yet. The initial IPA run was pending at the time of this commit.
