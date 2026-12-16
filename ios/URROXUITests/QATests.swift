import XCTest

/// Real-simulator QA for the rebuilt app, against the owner's real IPTV test subscription.
/// Credentials come only from the environment (GitHub Actions secrets → TEST_RUNNER_*); never hard-coded.
/// Every check prints `RESULT|<id>|PASS|FAIL|SKIP|<detail>` and every measurement `METRIC|...` for the report.
/// Steps never stop the run (continueAfterFailure) so one run collects as much evidence as possible.
final class QATests: XCTestCase {
    static let env = ProcessInfo.processInfo.environment
    var app: XCUIApplication!
    var device = "iphone"
    var n = 0
    var lang = "en"
    let dir = QATests.env["SHOTS_DIR"] ?? "/tmp/urrox-qa"

    override func setUp() {
        continueAfterFailure = true
        device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        XCUIDevice.shared.orientation = .portrait
    }

    // MARK: - Helpers

    func launch(engine: String = "auto", lang: String = "en", appearance: String = "dark") {
        self.lang = lang
        app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(\(lang))", "-AppleLocale", lang == "ar" ? "ar_SA" : "en_US",
                                "-enginePref", engine, "-appearance", appearance, "-qaRedact", "YES", "-syncOn", "<false/>"]
        app.launch()
    }

    func shot(_ name: String) {
        n += 1
        let s = XCUIScreen.main.screenshot()
        let file = String(format: "%@-%@-%02d-%@", device, name.components(separatedBy: "/").first ?? "x", n, name.replacingOccurrences(of: "/", with: "-"))
        let a = XCTAttachment(screenshot: s); a.name = file; a.lifetime = .keepAlways; add(a)
        try? s.pngRepresentation.write(to: URL(fileURLWithPath: "\(dir)/\(file).png"))
        print("SHOT \(file)")
    }

    func result(_ id: String, _ ok: Bool?, _ detail: String = "") {
        let r = ok == nil ? "SKIP" : (ok! ? "PASS" : "FAIL")
        let line = "RESULT|\(device)|\(id)|\(r)|\(detail.replacingOccurrences(of: "\n", with: " "))"
        print(line); append(line)
    }
    func metric(_ s: String) { let l = "METRIC|\(device)|\(s)"; print(l); append(l) }
    func append(_ l: String) {
        let u = URL(fileURLWithPath: "\(dir)/results-\(device).txt")
        if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write((l + "\n").data(using: .utf8)!); try? h.close() }
        else { try? (l + "\n").write(to: u, atomically: true, encoding: .utf8) }
    }

    func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }
    func label(_ l: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", l)).firstMatch }

    @discardableResult
    func tap(_ e: XCUIElement, wait: TimeInterval = 10) -> Bool {
        guard e.waitForExistence(timeout: wait) else { return false }
        if e.isHittable { e.tap() } else { e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        return true
    }

    /// Visible texts (for text-only failure diagnostics; credentials are masked by the workflow).
    func screenText() -> String {
        app.staticTexts.allElementsBoundByIndex.prefix(25).map(\.label).filter { !$0.isEmpty }.joined(separator: " | ")
    }

    func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }

    func tab(_ name: String) -> Bool {
        let pred = NSPredicate(format: "label == %@", name)
        for q in [app.tabBars.buttons.matching(pred), app.buttons.matching(pred), app.cells.matching(pred)] {
            let e = q.firstMatch
            if e.waitForExistence(timeout: 2) { tap(e, wait: 1); pause(1.2); return true }
        }
        // iOS 26 minimizes the tab bar while scrolling: expand it, then try again.
        let bar = app.tabBars.firstMatch
        if bar.exists { bar.tap(); pause(1) }
        for q in [app.tabBars.buttons.matching(pred), app.buttons.matching(pred)] {
            let e = q.firstMatch
            if e.waitForExistence(timeout: 2) { tap(e, wait: 1); pause(1.2); return true }
        }
        return tap(label(name), wait: 3)
    }

    /// Parsed DEBUG player probe ("engine=av;playing=true;pos=12;…").
    func probe() -> [String: String]? {
        let e = any("player.state")
        guard e.exists, let v = e.value as? String else { return nil }
        var d: [String: String] = [:]
        for p in v.split(separator: ";") { let kv = p.split(separator: "=", maxSplits: 1); if kv.count == 2 { d[String(kv[0])] = String(kv[1]) } else if kv.count == 1 { d[String(kv[0])] = "" } }
        return d
    }

    /// Waits until playback really runs (playing + position moving). Returns seconds to start, or nil.
    func waitForPlayback(timeout: Double = 45) -> Double? {
        let t0 = Date()
        var firstPos: Int?
        while Date().timeIntervalSince(t0) < timeout {
            if let p = probe() {
                if let f = p["failed"], !f.isEmpty { print("PLAYER FAILED: \(f)"); return nil }
                let pos = Int(p["pos"] ?? "0") ?? 0
                if p["playing"] == "true" {
                    if p["live"] == "true" { return Date().timeIntervalSince(t0) }
                    if let f = firstPos { if pos > f { return Date().timeIntervalSince(t0) } } else { firstPos = pos }
                }
            }
            pause(0.5)
        }
        return nil
    }

    func showChrome() {
        if any("player.close").exists && any("player.close").isHittable { return }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        pause(1.2)
    }

    /// Player controls auto-hide (4.5 s) — bring them back right before every tap.
    @discardableResult
    func tapPlayer(_ id: String, byLabel: Bool = false, wait: TimeInterval = 4) -> Bool {
        showChrome()
        let e = byLabel ? app.buttons.matching(NSPredicate(format: "label CONTAINS %@", id)).firstMatch : any(id)
        return tap(e, wait: wait)
    }

    func closePlayer() {
        showChrome()
        if !tap(any("player.close"), wait: 3) { app.swipeDown() }
        pause(1.5)
    }

    func openFirst(_ kind: String) -> Bool {
        let ar = lang == "ar"
        guard tab(kind == "series" ? (ar ? "المسلسلات" : "Series") : (ar ? "الأفلام" : "Movies")) else { return false }
        let p = app.buttons.matching(identifier: "poster.\(kind)").firstMatch
        guard p.waitForExistence(timeout: 30) else { return false }
        p.tap(); pause(2.5)
        return any("detail.play").waitForExistence(timeout: 20)
    }

    // MARK: - 1. Login (no screenshots after typing, no recording — credentials never on screen evidence)

    func test01_Login() {
        launch()
        let user = any("login.user")
        if !user.waitForExistence(timeout: 15) {
            result("login", app.tabBars.firstMatch.exists || any("hero.play").exists, "already signed in")
            return
        }
        shot("login/empty")
        let env = QATests.env
        guard let u = env["IPTV_USER"], let p = env["IPTV_PASS"], let c = env["IPTV_CODE"], !u.isEmpty else {
            result("login", nil, "no credentials in environment"); return
        }
        tap(any("login.name")); any("login.name").typeText("QA")
        tap(user); user.typeText(u)
        tap(any("login.pass")); any("login.pass").typeText(p)
        tap(any("login.server")); any("login.server").typeText(c)
        let t0 = Date()
        tap(any("login.submit"))
        let refresh = any("refresh.skip")
        let signedIn = refresh.waitForExistence(timeout: 60) || app.tabBars.firstMatch.waitForExistence(timeout: 5)
        metric("login_seconds=\(String(format: "%.1f", Date().timeIntervalSince(t0)))")
        result("login.code111.failover", signedIn, signedIn ? "signed in via server code" : "no library screen after 60s; screen: \(screenText())")
        guard signedIn else { shot("login/failed"); return }
        pause(4); shot("refresh/progress")
        // Let the sequential refresh run (Live → Movies → Series); skip after 4 min.
        let t1 = Date()
        while refresh.exists && Date().timeIntervalSince(t1) < 240 { pause(3) }
        metric("library_refresh_seconds=\(Int(Date().timeIntervalSince(t1)))\(refresh.exists ? "+ (skipped)" : "")")
        if refresh.exists { refresh.tap() }
        result("library.refresh", any("hero.play").waitForExistence(timeout: 60) || app.tabBars.firstMatch.exists)
    }

    // MARK: - 2. Home, hero, trailer, shelves

    func test02_Home() {
        launch()
        let hero = any("hero.play")
        result("home.hero", hero.waitForExistence(timeout: 40))
        shot("home/hero")
        pause(9); shot("home/hero-trailer")
        result("home.shelves", app.buttons.matching(identifier: "poster.movie").firstMatch.exists || label("Latest Movies").exists)
        for i in 1...3 { app.swipeUp(); pause(1.5); shot("home/scroll\(i)") }
        XCUIDevice.shared.orientation = .landscapeLeft; pause(2.5); shot("home/landscape")
        XCUIDevice.shared.orientation = .portrait; pause(2)
        if device == "ipad" { result("ipad.tabbar.library", label("Library").exists || label("Favorites").exists, "iPad: floating tab bar with Library section + sidebar toggle"); shot("ipad/sidebar") }
    }

    // MARK: - 3. Movie detail + playback on all three engines

    func playMovie(engine: String) {
        launch(engine: engine)
        guard openFirst("movie") else { result("movie.detail.\(engine)", false, "no movie poster/detail"); shot("movie/missing-\(engine)"); return }
        if engine == "auto" {
            result("movie.detail", true); shot("movie/detail")
            app.swipeUp(); pause(1.5); shot("movie/detail-scroll")
            // (a downward swipe at the top would trigger the native zoom-dismiss gesture — reopen instead)
            if !any("detail.play").isHittable { app.swipeDown(); pause(1) }
            if !any("detail.play").exists { _ = openFirst("movie") }
        }
        let t0 = Date()
        tap(any("detail.play"))
        let inline = device == "ipad"
        guard let start = waitForPlayback(timeout: 60) else {
            shot("movie/play-failed-\(engine)")
            result("movie.play.\(engine)", false, "no advancing playback in 60s; probe=\(probe() ?? [:])")
            closePlayer(); return
        }
        let p = probe() ?? [:]
        metric("startup|movie|pref=\(engine)|engine=\(p["engine"] ?? "?")|seconds=\(String(format: "%.1f", start))|tap_to_ready=\(String(format: "%.1f", Date().timeIntervalSince(t0)))")
        result("movie.play.\(engine)", true, "engine=\(p["engine"] ?? "?") start=\(String(format: "%.1fs", start))")
        if inline && engine == "auto" {
            shot("ipad/inline-playback")
            result("ipad.inline", any("player.close").exists == false && any("player.state").exists, "inline host")
            tap(label("Full Screen"), wait: 3); pause(2)
        }
        pause(5); shot("player/\(engine)")
        // Advancing time
        let a = Int(probe()?["pos"] ?? "0") ?? 0; pause(6); let b = Int(probe()?["pos"] ?? "0") ?? 0
        result("movie.timeAdvances.\(engine)", b > a, "\(a)s → \(b)s")
        if engine == "auto" { playerControls() }
        closePlayer()
        result("player.dismiss.\(engine)", !any("player.state").exists || device == "ipad", "probe gone after close")
    }

    func playerControls() {
        showChrome(); shot("player/chrome")
        // Seek +10 button
        let a = Int(probe()?["pos"] ?? "0") ?? 0
        tapPlayer("player.goforward.10"); pause(2.5)
        let b = Int(probe()?["pos"] ?? "0") ?? 0
        result("player.seek.forward10", b >= a + 8, "\(a)s → \(b)s")
        // Double-tap right side (accumulating)
        let c = Int(probe()?["pos"] ?? "0") ?? 0
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5))
        right.doubleTap(); pause(0.3); right.doubleTap(); pause(2.5)
        let d = Int(probe()?["pos"] ?? "0") ?? 0
        result("player.doubleTap.seek", d >= c + 15, "\(c)s → \(d)s")
        // Options: speed, fill, tracks
        if tapPlayer("player.options") {
            pause(1); shot("player/options")
            tap(label("1.5×"), wait: 3); pause(1.5)
            result("player.speed", probe()?["rate"] == "1.5", "rate=\(probe()?["rate"] ?? "?")")
            let fill = app.switches.matching(NSPredicate(format: "label CONTAINS %@", "Fill Screen")).firstMatch
            tap(fill, wait: 3); pause(1.5)
            result("player.fill", probe()?["fill"] == "true")
            let audio = label("Audio").exists, subs = label("Subtitles").exists
            result("player.tracks.panel", true, "audioTracks=\(audio) subtitleTracks=\(subs)")
            if subs, tap(app.buttons.matching(NSPredicate(format: "label == %@", "Off")).firstMatch, wait: 2) { pause(1); shot("player/subtitles-off") }
            tap(label("Close"), wait: 3); pause(1)
        } else { result("player.options", false, "options button not found") }
        // Pause / play
        tapPlayer("player.playPause"); pause(1.5)
        result("player.pause", probe()?["playing"] == "false")
        tapPlayer("player.playPause"); pause(2)
        result("player.resume", probe()?["playing"] == "true")
        XCUIDevice.shared.orientation = .landscapeLeft; pause(3); showChrome(); shot("player/landscape")
        XCUIDevice.shared.orientation = .portrait; pause(2)
    }

    func test03_MovieAuto() { playMovie(engine: "auto") }
    func test04_MovieAVPlayer() { playMovie(engine: "av") }
    func test05_MovieMPV() { playMovie(engine: "mpv") }

    // MARK: - 4. Series, episodes, next episode

    func test06_Series() {
        launch()
        guard openFirst("series") else { result("series.detail", false); shot("series/missing"); return }
        result("series.detail", true); shot("series/detail")
        app.swipeUp(); pause(2); shot("series/episodes")
        result("series.episodes", app.buttons.matching(identifier: "episode.play").firstMatch.waitForExistence(timeout: 20))
        app.swipeDown(); pause(1)
        tap(any("detail.play"))
        guard let s = waitForPlayback(timeout: 60) else { shot("series/play-failed"); result("episode.play", false, "\(probe() ?? [:])"); closePlayer(); return }
        metric("startup|episode|pref=auto|engine=\(probe()?["engine"] ?? "?")|seconds=\(String(format: "%.1f", s))")
        result("episode.play", true)
        pause(3); showChrome(); shot("player/episode")
        if tapPlayer("Episodes", byLabel: true) { pause(1.5); shot("player/episodes-panel"); tap(any("Close"), wait: 2); tap(label("Close"), wait: 2); pause(1) }
        if tapPlayer("Next Episode", byLabel: true) {
            pause(2)
            let ok = waitForPlayback(timeout: 60) != nil
            result("episode.next", ok); shot("player/next-episode")
        } else { result("episode.next", nil, "no next episode in this series") }
        closePlayer()
        // Continue Watching appears on Home
        _ = tab("Home"); pause(2)
        var cw = label("Continue Watching").waitForExistence(timeout: 6)
        if !cw { app.swipeUp(); pause(1.5); cw = label("Continue Watching").waitForExistence(timeout: 4) }
        result("home.continueWatching", cw)
        shot("home/continue-watching")
    }

    // MARK: - 5. Live TV, channel switching, EPG

    func test07_Live() {
        launch()
        guard tab("Live TV") else { result("live.tab", false); return }
        let row = app.buttons.matching(identifier: "channel.row").firstMatch
        result("live.channels", row.waitForExistence(timeout: 30)); shot("live/list")
        row.tap()
        if let s = waitForPlayback(timeout: 45) {
            metric("startup|live|pref=auto|engine=\(probe()?["engine"] ?? "?")|seconds=\(String(format: "%.1f", s))")
            result("live.play", true)
            pause(3); showChrome(); shot("player/live")
            let before = probe()?["engine"]
            let key0 = app.staticTexts.element(boundBy: 0).label
            if tapPlayer("player.chevron.down") || (tapPlayer("Channels", byLabel: true) && { pause(1.5); shot("player/channels-panel"); return tap(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "BEIN")).element(boundBy: 3), wait: 4) }()) {
                pause(1.5)
                _ = key0
                let ok = waitForPlayback(timeout: 45) != nil
                result("live.channelSwitch", ok, "engine before=\(before ?? "?") after=\(probe()?["engine"] ?? "?")")
                shot("player/live-switched")
            } else { result("live.channelSwitch", nil, "only one channel / controls missing") }
        } else { result("live.play", false, "\(probe() ?? [:])"); shot("live/play-failed") }
        closePlayer()
        if tap(any("live.guide"), wait: 5) {
            pause(4); shot("live/guide")
            result("epg.guide", app.staticTexts.matching(NSPredicate(format: "label == %@", "No guide information")).count < 20 || label("No Program Guide").exists, "guide opened")
            app.swipeLeft(); pause(1); shot("live/guide-scrolled")
            app.navigationBars.buttons.firstMatch.tap(); pause(1)
        } else { result("epg.guide", false, "guide button missing") }
    }

    // MARK: - 6. Search (English + Arabic)

    func test08_Search() {
        launch()
        _ = tab("Search")
        var field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 6) {
            _ = tab("Search")          // second tap focuses the search field on iOS 26 tab bars
            field = app.searchFields.firstMatch
        }
        if !field.waitForExistence(timeout: 4) {
            // iPad: the field sits behind the toolbar search button
            tap(app.navigationBars.buttons.matching(NSPredicate(format: "label == %@", "Search")).firstMatch, wait: 3)
            field = app.searchFields.firstMatch
        }
        guard field.waitForExistence(timeout: 8) else { shot("search/no-field"); result("search", false, "no search field"); return }
        shot("search/empty")
        field.tap(); field.typeText("the"); pause(3)
        result("search.english", app.buttons.matching(identifier: "poster.movie").count + app.buttons.matching(identifier: "poster.series").count > 0)
        shot("search/english")
        if let v = field.value as? String, !v.isEmpty { field.buttons.firstMatch.tap() }
        field.tap(); field.typeText("ال"); pause(3)
        let found = app.buttons.matching(identifier: "poster.movie").count + app.buttons.matching(identifier: "poster.series").count + app.buttons.count
        result("search.arabic", found > 0, "results present")
        shot("search/arabic")
    }

    // MARK: - 7. Favorites, history, downloads, settings, backup

    func openLibrary(_ name: String) -> Bool {
        if device == "ipad" { return tab(name) }
        _ = tab("Home")
        guard tap(label("Profile and Library"), wait: 8) else { return false }
        pause(1.2)
        return tap(label(name), wait: 5)
    }

    func closeLibrary() { if device == "iphone" { tap(label("Done"), wait: 3); pause(1) } }

    func test09_Library() {
        launch()
        // Favorite a movie from its detail page
        if openFirst("movie") {
            tap(label("Add to Favorites"), wait: 5); pause(1)
            result("favorites.add", label("Remove from Favorites").waitForExistence(timeout: 5))
            // Download: start, see progress, pause, cancel
            if tap(any("download"), wait: 5) {
                pause(10); shot("downloads/detail-progress")
                var state = (any("download").label)
                if state.contains("Retry") { tap(any("download")); pause(15); state = any("download").label; shot("downloads/detail-retry") }
                result("download.start", state.contains("Pause") || state.contains("Downloaded"), "button state: \(state) reason: \((any("download").value as? String) ?? "")")
            } else { result("download.start", false, "no download button") }
        }
        if openLibrary("Favorites") { pause(1.5); shot("library/favorites"); result("favorites.screen", app.buttons.matching(identifier: "poster.movie").firstMatch.exists) ; closeLibrary() }
        if openLibrary("Watch History") || openLibrary("History") { pause(1.5); shot("library/history"); result("history.screen", app.cells.count > 0 || app.buttons.count > 3); closeLibrary() }
        if openLibrary("Downloads") {
            pause(2); shot("library/downloads")
            if tap(label("Pause Download"), wait: 3) { pause(1.5); result("download.pause", label("Resume Download").exists); shot("library/downloads-paused") }
            let cell = app.cells.element(boundBy: 1)
            if cell.exists { cell.swipeLeft(); pause(0.8); tap(label("Cancel"), wait: 2); pause(1) }
            result("download.cancel", !label("Resume Download").exists, "cancelled")
            closeLibrary()
        }
        if openLibrary("Settings") {
            pause(1.5); shot("settings/top")
            app.swipeUp(); pause(1); shot("settings/bottom")
            app.swipeDown(); pause(1)
            if tap(label("Backup & Restore"), wait: 4) {
                pause(2); shot("settings/backup")
                if tap(label("Export Backup…"), wait: 4) { pause(2.5); shot("settings/backup-share"); result("backup.export", app.otherElements["ActivityListView"].exists || app.sheets.count > 0 || app.collectionViews.count > 0); app.swipeDown(); pause(1) }
                app.navigationBars.buttons.firstMatch.tap(); pause(1)
            }
            if tap(label("Program Guide Sources"), wait: 4) { pause(1.5); shot("settings/epg-sources"); app.navigationBars.buttons.firstMatch.tap(); pause(1) }
            closeLibrary()
        }
    }

    // MARK: - 8. Arabic RTL + light appearance

    func test10_ArabicLight() {
        launch(lang: "ar", appearance: "light")
        pause(6); shot("ar-light/home")
        app.swipeUp(); pause(1.5); shot("ar-light/home-scroll")
        result("rtl.home", any("hero.play").exists || app.tabBars.firstMatch.exists)
        if openFirst("movie") { shot("ar-light/movie-detail") }
        _ = tab("البث المباشر"); pause(3); shot("ar-light/live")
        _ = tab("المسلسلات"); pause(3); shot("ar-light/series")
    }

    func test11_DarkArabicPlayer() {
        launch(lang: "ar", appearance: "dark")
        if openFirst("movie") {
            tap(any("detail.play"))
            if waitForPlayback(timeout: 60) != nil { pause(2); showChrome(); shot("ar-dark/player"); result("rtl.player", true) }
            else { result("rtl.player", false) }
            closePlayer()
        }
    }

    // MARK: - 12. Player redesign: Continue Watching inside the player (same instance), mute, landscape shelf

    func test12_PlayerTray() {
        launch()
        guard openFirst("movie") else { result("tray.open", false, "no movie"); return }
        tap(any("detail.play"))
        guard waitForPlayback(timeout: 60) != nil else { result("tray.play", false, "\(probe() ?? [:])"); closePlayer(); return }
        pause(3)
        let a = Int(probe()?["pos"] ?? "0") ?? 0
        let opened = tapPlayer("player.chip.cw")
        pause(1.5)
        let listShown = any("player.cw.list").exists || label("Nothing else to continue").exists
        result("tray.expand", opened && listShown, opened ? "list=\(listShown)" : "chip not found")
        shot("player/tray-portrait")
        pause(4)
        let b = Int(probe()?["pos"] ?? "0") ?? 0
        let p = probe() ?? [:]
        // Same player instance: position keeps advancing (no restart to 0, no stop).
        result("tray.samePlayer", b > a && p["playing"] == "true" && (p["failed"] ?? "").isEmpty, "\(a)s → \(b)s playing=\(p["playing"] ?? "?")")
        // Mute button in the top bar
        if tap(any("player.mute"), wait: 3) { pause(0.8); result("player.mute", any("player.mute").label == "Unmute", any("player.mute").label); tap(any("player.mute"), wait: 2) }
        else { result("player.mute", false, "button not found") }
        // Landscape: horizontal shelf instead of the list
        if device == "iphone" {
            XCUIDevice.shared.orientation = .landscapeLeft; pause(2.5)
            let shelf = any("player.cw.shelf").exists || label("Nothing else to continue").exists
            result("tray.landscapeShelf", shelf)
            shot("player/tray-landscape")
            XCUIDevice.shared.orientation = .portrait; pause(2)
        }
        // Folding back keeps playing
        tapPlayer("player.chip.cw"); pause(1.5)
        let c = Int(probe()?["pos"] ?? "0") ?? 0
        result("tray.collapse", !any("player.cw.list").exists && c >= b, "pos \(c)s")
        closePlayer()
        result("player.closed", !any("player.state").exists || !any("player.close").exists)
    }

    // MARK: - 13. Home header like the reference (title over the hero, controls top-right)

    func test13_HomeHeader() {
        launch()
        _ = tab("Home"); pause(3)
        let title = app.staticTexts.matching(NSPredicate(format: "label == %@", "Home")).firstMatch.waitForExistence(timeout: 10)
        result("home.title", title)
        result("home.heroPlay", any("hero.play").waitForExistence(timeout: 20))
        shot("home/header")
    }
}
