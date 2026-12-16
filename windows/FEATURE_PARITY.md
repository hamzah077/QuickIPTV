# Feature parity checklist (old Windows app → rebuild)

Legend: ✅ implemented & compiles · ⚠️ implemented, needs runtime check on a real PC · ➕ new · ➖ removed (reason)

## Accounts
- ✅ Xtream login, multiple accounts, switch, delete, edit
- ✅ Subscription link paste (get.php?username&password)
- ✅ Account details: status, expiry, days left, connections, trial
- ➕ Server codes (111 with its 5 addresses) + bounded failover (same table as iOS/Android)
- ➕ Passwords encrypted with DPAPI; old plain-text passwords migrated on first start
- ✅ Restore backup from the login screen

## Library & browsing
- ✅ Home: hero, Continue Watching, Live Now, Latest Movies, Latest Series, Favorites, category shelves
- ✅ Movies / Series: hero, latest, every category, See All grid with sorting (added / title / year / rating)
- ✅ Details: backdrop, logo, metadata, Play/Resume (correct next episode), favorite, download, trailer, plot (expand),
  seasons + episodes (stills, progress), cast & crew, collection (library matches only), more like this
- ⚠️ Poster → details shared-element transition and reverse (needs a visual check)
- ✅ Favorites (movies, series, channels), History (grouped by day, resume, remove, clear), Downloads (pause / resume /
  cancel / retry / delete / offline play / storage / open folder)

## Search
- ✅ Category grid with the newest-added title's poster (cached TMDB → provider → next newest)
- ✅ Instant local results, Arabic normalization, channel numbers, partial words, 1-letter typo tolerance, recent searches
- ✅ Ctrl+K / Ctrl+F

## Live TV & guide
- ✅ Categories, favorites, history, search, numbers, logos, now + progress, channel info, Watch
- ➕ XMLTV guide (URLs in Settings, optional subscription xmltv.php), timeline guide view with current-time line
- ➖ Live preview while browsing (prompt + server rule: no streams before Play)
- ➖ Program reminders (no reminder system existed; not added)

## Player
- ⚠️ In-window player, floating glass controls, auto-hide + cursor hide, click = pause, double-click = fullscreen
- ✅ ±10 s, scrubber with time preview, elapsed / remaining, audio & subtitle tracks, speed, Fit/Fill, playback info
- ✅ Volume capsule from the speaker icon (player volume only), keyboard ↑/↓/M, wheel
- ✅ Next episode, Up Next card, auto next, Episodes / Channels / Continue Watching panels under the shrunk video
- ✅ Progress saved every 5 s and on close; failover to the next address on stream failure
- ➖ Separate PiP window (the prompt asks for one player surface, no floating mini-player)

## Settings
- ✅ Account, Appearance (system/dark/light), Language (EN/AR), Playback, Hardware acceleration, Subtitles, Audio,
  Network (connection protection), Teasers, Library updates (auto interval, refresh), Guide, Downloads folder,
  Synchronization, Backup and Restore, About

## Sync & backup
- ✅ Same Cloudflare sync protocol and conflict rules (newest wins, removals respected) — backend untouched
- ✅ Backup v2 JSON (iOS/Android/Windows compatible), merge, optional password

## Teaser
- ⚠️ Official YouTube IFrame player via WebView2 (composition control), muted by default, captions by YouTube,
  stops on navigation / player / scroll-out. ➖ yt-dlp extraction removed (not compliant with the provider's terms).
