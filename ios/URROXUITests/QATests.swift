import XCTest

/// رحلات المستخدم الآلية على المحاكي (مع ios/QA/mock_server.py — بيانات وهمية فقط).
/// كل تأكيد يعتمد على حالة التطبيق الفعلية (QAProbe) أو عداد السيرفر. ما تنحفظ ولا تنرفع أي لقطات: فحص الشكل يطلع نص بس.
/// الترتيب أبجدي: test01 يسجل الدخول والباقي يكمل على نفس الحساب.
final class QATests: XCTestCase {
    var app: XCUIApplication!
    var fails = 0
    let env = ProcessInfo.processInfo.environment
    var lang: String { env["QA_LANG"] ?? "ar" }
    var look: String { env["QA_LOOK"] ?? "dark" }

    override func setUp() {
        continueAfterFailure = true
        mode([:])
        XCUIDevice.shared.orientation = .portrait
    }
    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    // MARK: أدوات

    func launch(_ extra: [String] = [], lang l: String? = nil, login: Bool = true) {
        app = XCUIApplication()
        let l = l ?? lang
        app.launchArguments = ["-AppleLanguages", "(\(l))", "-AppleLocale", l == "ar" ? "ar_SA" : "en_US", "-syncUrl", "http://127.0.0.1:8000",
                               "-syncIntroShown2026", "YES", "-appearance", look, "-qaProbe", "1"]
            + (login ? ["-qaLogin", "http://127.0.0.1:8000|test|test"] : [])
            + (extra.contains("-heroTrailer") ? [] : ["-heroTrailer", "NO"]) + extra
        try? FileManager.default.removeItem(atPath: "/tmp/qa_app.json")
        app.launch()
    }

    func json(_ p: String) -> [String: Any] {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: p)) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
    }
    var st: [String: Any] { json("/tmp/qa_app.json") }
    var srv: [String: Any] { json("/tmp/qa_stats.json") }
    func num(_ k: String) -> Double { (st[k] as? NSNumber)?.doubleValue ?? -1 }
    func str(_ k: String) -> String { st[k] as? String ?? "" }
    func flag(_ k: String) -> Bool { st[k] as? Bool ?? false }
    func srvNum(_ k: String) -> Int { (srv[k] as? NSNumber)?.intValue ?? 0 }
    func mode(_ m: [String: Any]) {
        try? JSONSerialization.data(withJSONObject: m).write(to: URL(fileURLWithPath: "/tmp/qa_mode.json"))
    }
    @discardableResult func wait(_ s: Double, _ c: () -> Bool) -> Bool {
        let e = Date().addingTimeInterval(s)
        while Date() < e { if c() { return true }; Thread.sleep(forTimeInterval: 0.25) }
        return c()
    }
    func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }
    func f1(_ d: Double) -> String { String(format: "%.1f", d) }

    func check(_ ok: Bool, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        print("QA|\(ok ? "PASS" : "FAIL")|\(name)|\(what)")
        if !ok {
            fails += 1
            if fails == 1, app != nil, app.state == .runningForeground { layout("FAIL", list: true) }
            XCTFail(what, file: file, line: line)
        }
    }
    func note(_ s: String) { print("QA|INFO|\(name)|\(s)") }
    /// يصفر عداد التعليق (استعلامات الاختبار نفسها توقف الواجهة، فنقيس بس بفترة هادية بدونها)
    func quiet(_ label: String, _ s: Double, _ act: () -> Void) {
        FileManager.default.createFile(atPath: "/tmp/qa_reset", contents: Data()); pause(1.1)
        act(); pause(s); perf(label)
    }
    func perf(_ label: String) {
        note("PERF \(label): mem=\(Int(num("mem")))MB worstStall=\(Int(num("worst")))ms totalStall=\(Int(num("stall")))ms stalls=\(Int(num("stalls")))")
    }

    /// فحص الشاشة نصيا: أزرار أصغر من ٤٤، أزرار متداخلة، عناصر طالعة برا الشاشة — وقائمة العناصر لو list
    func layout(_ screen: String, list: Bool = false) {
        guard let snap = try? app.snapshot() else { note("LAYOUT \(screen): no snapshot"); return }
        let W = snap.frame
        var btns: [(String, CGRect)] = [], texts: [(String, CGRect)] = []
        func walk(_ s: XCUIElementSnapshot, _ inButton: Bool) {
            let f = s.frame
            let visible = f.width > 1 && f.height > 1 && f.intersects(W)
            let isB = s.elementType == .button || s.elementType == .popUpButton
            if visible {
                let l = s.label.isEmpty ? (s.identifier.isEmpty ? "?" : "#" + s.identifier) : s.label
                if isB { btns.append((l, f)) } else if s.elementType == .staticText { texts.append((l, f)) }
            }
            for c in s.children { walk(c, inButton || isB) }
        }
        walk(snap, false)
        func r(_ f: CGRect) -> String { "\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))" }
        let small = btns.filter { $0.1.width < 43.5 || $0.1.height < 43.5 }.map { "\($0.0.prefix(22))[\(r($0.1))]" }
        var over: [String] = []
        for i in btns.indices { for j in btns.indices where j > i {
            let a = btns[i].1, b = btns[j].1, x = a.intersection(b)
            guard !x.isNull, x.width > 6, x.height > 6, !a.insetBy(dx: -2, dy: -2).contains(b), !b.insetBy(dx: -2, dy: -2).contains(a) else { continue }
            over.append("\(btns[i].0.prefix(16))×\(btns[j].0.prefix(16))")
        } }
        let unnamed = btns.filter { $0.0 == "?" || $0.0.hasPrefix("#") }.map { "\($0.0)[\(r($0.1))]" }
        let cut = texts.filter { $0.1.minX < W.minX - 1 && $0.1.maxX > W.minX + 4 && $0.1.width < W.width }.map { String($0.0.prefix(20)) }
        note("LAYOUT \(screen) \(Int(W.width))x\(Int(W.height)): buttons=\(btns.count) small=\(small.prefix(10)) overlap=\(over.prefix(8)) unnamed=\(unnamed.prefix(6)) offLeft=\(cut.prefix(4))")
        if list {
            note("BUTTONS \(screen): " + btns.prefix(45).map { "\($0.0.prefix(28))[\(r($0.1))]" }.joined(separator: " ; "))
            note("TEXTS \(screen): " + texts.prefix(45).map { "\($0.0.prefix(40))[\(r($0.1))]" }.joined(separator: " ; "))
        }
    }

    func mark(_ s: String) {
        let l = "\(s) \(Date().timeIntervalSince1970)\n", u = URL(fileURLWithPath: "/tmp/qa_marks.txt")
        if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(Data(l.utf8)); try? h.close() }
        else { try? Data(l.utf8).write(to: u) }
    }
    func btn(_ label: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch }
    func btnHas(_ s: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", s)).firstMatch }
    func ident(_ id: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == %@", id)).firstMatch }
    @discardableResult func tap(_ e: XCUIElement, _ w: Double = 8) -> Bool {
        guard e.waitForExistence(timeout: w) else { note("MISS \(e)"); return false }
        // (snapshot ترجع خطأ بدون ما تطيح الاختبار لو الزر اختفى بنفس اللحظة، مثل أزرار المشغل)
        guard let f = try? e.snapshot().frame, f.width > 0 else { note("MISS (اختفى) \(e)"); return false }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.midY)).tap()
        return true
    }
    func pt(_ x: Double, _ y: Double) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
    func tab(_ i: Int) {
        let b = app.tabBars.buttons.element(boundBy: i)
        if b.waitForExistence(timeout: 8) { b.tap() } else { note("MISS tab \(i)") }
        pause(1.2)
    }
    func ready() { check(wait(120) { self.num("movies") > 1000 && self.num("channels") > 100 && !self.flag("updating") }, "المكتبة تحملت من الجهاز") }

    /// يفتح عمل من البحث
    func search(_ q: String, open: String) {
        let f = app.textFields.firstMatch
        if !(f.exists && f.isHittable) { tab(4) }          // البحث مفتوح أصلا؟ الشريط السفلي مخفي
        guard f.waitForExistence(timeout: 8) else { check(false, "خانة البحث (آخر نبضة قبل \(Int(Date().timeIntervalSince1970 - num("t"))) ث، path=\(Int(num("path"))))"); return }
        let x = btn("مسح").exists ? btn("مسح") : btn("Clear")
        if x.exists { x.tap() } else { f.tap() }
        pause(0.8); f.typeText(q); pause(2.5)
        // (السطر اللي فيه «،» = نتيجة؛ اللي بدونها اقتراح بحث)
        let p = num("path"), row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND (label CONTAINS '،' OR label CONTAINS ', ')", open)).firstMatch
        guard row.waitForExistence(timeout: 8) else { check(false, "نتيجة البحث: \(open)"); return }
        let fr = row.frame; row.tap(); pause(2.8)
        // ضغطة ضاعت؟ نسجل كل التفاصيل ونعيد مرة عشان باقي الرحلة تكمل
        if num("path") <= p, str("key").isEmpty {
            check(false, "ضغطة النتيجة ضاعت: \(open) (path=\(Int(num("path"))) frame=\(Int(fr.minY))→\(row.exists ? Int(row.frame.minY) : -1))")
            if row.exists { row.tap(); pause(2.8) }
        }
        check(num("path") > p, "نتيجة البحث تفتح: \(open)")
    }
    var playButton: XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == 'تشغيل' OR label BEGINSWITH 'تشغيل ·' OR label BEGINSWITH 'متابعة' OR label BEGINSWITH 'الحلقة التالية' OR identifier == 'primaryPlay' OR label == 'Play' OR label BEGINSWITH 'Resume' OR label BEGINSWITH 'Continue'")).firstMatch
    }
    func play() {
        if tap(playButton, 6) { return }
        // زر «▶ خط التقدم والباقي»: أعرض زر بالنص تحت الاسم
        let wide = app.buttons.allElementsBoundByIndex.first { $0.frame.height >= 50 && $0.frame.height < 60 && $0.frame.width > 140 }
        if let wide { wide.tap() } else { check(false, "زر التشغيل") }
    }
    func showControls() { if !btn("إغلاق").exists { pt(0.5, 0.2).tap(); pause(0.7) } }
    func closePlayer() {
        for _ in 0..<3 where !str("key").isEmpty { showControls(); tap(btn("إغلاق"), 3); wait(3) { self.str("key").isEmpty } }
        check(wait(3) { self.str("key").isEmpty }, "إغلاق المشغل يوقف التشغيل"); pause(1)
    }
    func fill(_ e: XCUIElement, _ t: String) { e.tap(); pause(0.7); e.typeText(t) }

    // MARK: 01 الدخول

    func test01_Login() {
        launch(login: false)
        let tf = app.textFields
        check(tf.firstMatch.waitForExistence(timeout: 25), "شاشة الدخول")
        layout("login", list: true)
        // العين أول: الخانة السرية ما تقبل كتابة الاختبار على المحاكي أحيانا. وبعدها «التالي» بالكيبورد ينقل بين الخانات
        tap(btn("إظهار كلمة المرور")); pause(0.6)
        tf.element(boundBy: 0).tap(); pause(0.7)
        for t in ["QA\n", "test\n", "wrong\n", "http://127.0.0.1:8000\n"] { app.typeText(t); pause(0.6) }
        check(app.staticTexts["اسم المستخدم أو كلمة المرور غير صحيحة"].waitForExistence(timeout: 15), "كلمة مرور غلط = رسالة واضحة")
        let s = tf.element(boundBy: 2)
        s.tap(); pause(0.6)
        s.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "test\n")         // «التالي» ← خانة الخادم، ثم «انتقال» = دخول (زر الدخول ورا الكيبورد على SE)
        pause(0.6); app.typeText("\n")
        let t0 = Date()
        pause(1.2); layout("first-update", list: true)
        check(wait(120) { self.num("movies") > 20000 && self.num("channels") > 5000 && self.num("series") > 2000 && !self.flag("updating") }, "أول تحميل للمكتبة (٢٠ ألف فيلم)")
        note("PERF firstLoad \(f1(Date().timeIntervalSince(t0)))s")
        check(app.tabBars.firstMatch.waitForExistence(timeout: 15), "الرئيسية ظهرت")
        pause(3); layout("home", list: true); perf("afterLogin")
    }

    // MARK: 02 الرئيسية + الإقلاع

    func test02_Home() {
        launch(); ready(); pause(3)
        for i in 1...3 {
            app.terminate(); launch()          // بعدها قراءة ملف فقط (بدون استعلامات) = قياس نظيف
            wait(30) { self.num("movies") > 1000 }
            note("PERF launch#\(i) library after \(f1(num("up")))s"); pause(6); perf("launch#\(i)")
        }
        layout("home-warm")
        let c0 = pt(0.2, 0.35), c1 = pt(0.85, 0.35), dn = pt(0.5, 0.8), up = pt(0.5, 0.25)
        quiet("heroSwipe", 1) { for _ in 0..<4 { c0.press(forDuration: 0.03, thenDragTo: c1) } }
        quiet("homeScroll", 1) { for _ in 0..<4 { dn.press(forDuration: 0.03, thenDragTo: up) }; for _ in 0..<4 { up.press(forDuration: 0.03, thenDragTo: dn) } }
        for _ in 0..<2 { pt(0.2, 0.35).press(forDuration: 0.05, thenDragTo: pt(0.85, 0.35)); pause(1.2) }
        for i in 0..<5 { app.swipeUp(); pause(0.8); if i % 2 == 0 { layout("home-shelf-\(i)") } }
        perf("homeScroll")
        for (i, n) in [(1, "live"), (2, "movies"), (3, "series"), (4, "search")] { tab(i); pause(1.5); layout("tab-\(n)", list: true) }
        perf("tabs")
    }

    // MARK: 03 فيلم

    func test03_Movie() {
        launch(); ready()
        let r0 = srvNum("media")
        search("Sintel", open: "Sintel")
        check(num("path") == 1, "صفحة الفيلم"); layout("movie-details", list: true)
        app.swipeUp(); pause(1); layout("movie-details-2")
        app.swipeUp(); pause(1); layout("movie-details-3")
        for _ in 0..<4 { app.swipeDown(); pause(0.4) }
        if num("path") == 0 { note("السحب لتحت من أول الصفحة قفلها (طبيعي)"); search("Sintel", open: "Sintel") }
        let t0 = Date(); play()
        check(wait(30) { self.num("pos") > 0.5 && self.flag("playing") }, "الفيلم يشتغل فعلا (الوقت يمشي)")
        note("PERF movieStart wall=\(f1(Date().timeIntervalSince(t0)))s app=\(str("start")) | \(str("detail")) engine=\(str("engine"))")
        let p0 = num("pos"); pause(3)
        check(num("pos") > p0 + 1.5, "الوقت مستمر (\(f1(p0)) → \(f1(num("pos"))))")
        showControls(); layout("player", list: true)
        pause(6)
        let before = num("pos"); pt(0.85, 0.42).doubleTap(); pause(3)
        check(num("pos") >= before + 9, "ضغطتين يمين = +10 (\(Int(before)) → \(Int(num("pos"))))")
        showControls(); if !tap(ident("pause.fill"), 2) { showControls(); tap(ident("pause.fill"), 3) }; pause(1.2)
        let q = num("pos"); pause(2)
        check(!flag("playing") && abs(num("pos") - q) < 0.6, "الإيقاف المؤقت")
        tap(btn("Info"), 3); pause(1.5); layout("player-info", list: true)
        tap(btn("Continue Watching"), 3); pause(1.2); layout("player-recent"); tap(btn("Continue Watching"), 3); pause(1)
        showControls(); tap(ident("play.fill"), 4)
        check(wait(6) { self.flag("playing") }, "الاستكمال")
        wait(45) { self.num("pos") > 42 }
        let last = num("pos"); closePlayer()
        let saved = ((st["history"] as? [[String: Any]])?.first?["pos"] as? NSNumber)?.doubleValue ?? -1
        check(last > 40 && abs(saved - last) < 6, "الموضع محفوظ (\(Int(last)) → \(Int(saved)))")
        note("NET media requests=\(srvNum("media") - r0) maxActive=\(srvNum("max_active")) overlapMs=\(srvNum("overlap_ms")) ranges=\((srv["ranges"] as? [String])?.suffix(6) ?? [])")
        check(srvNum("overlap_ms") <= 300, "اتصال بث واحد بالسيرفر (تداخل \(srvNum("overlap_ms")) مللي ثانية)")
        layout("movie-resume", list: true)
        play()
        // (آخر ٦٠ ثانية = خلص الفيلم ويبدأ من أول، هذا تصميم التطبيق — والمقطع ١٢٠ ثانية)
        let from = last < 58 ? last : 0
        check(wait(20) { self.num("pos") > from - 6 && self.num("pos") > 0.5 && self.flag("playing") }, "يكمل من نفس المكان (\(Int(num("pos"))))")
        closePlayer(); perf("movie")
    }

    // MARK: 04 مسلسل: الحلقة التالية تشتغل لحالها

    func test04_Series() {
        launch(); ready()
        search("Series 2", open: "Series 2"); layout("series-details", list: true)
        app.swipeUp(); pause(1.2); layout("series-episodes", list: true)
        app.swipeDown(); pause(0.8)
        if num("path") == 0 { search("Series 2", open: "Series 2") }
        play()
        check(wait(30) { self.str("key").hasPrefix("ep:") && self.num("pos") > 0.5 }, "الحلقة تشتغل")
        let first = str("key")
        showControls(); layout("episode-player", list: true)
        if tap(btn("الحلقات"), 3) { pause(1.4); layout("player-episodes", list: true); tap(btn("الحلقات"), 3) }
        check(wait(45) { !self.str("key").isEmpty && self.str("key") != first }, "آخر الحلقة = التالية تشتغل لحالها (\(first) → \(str("key")) pos=\(f1(num("pos")))/\(f1(num("dur"))))")
        check(wait(15) { self.num("pos") > 0.5 }, "الحلقة التالية تمشي")
        closePlayer(); check(num("hcount") >= 2, "السجل فيه الحلقات")
    }

    // MARK: 05 المباشر

    func test05_Live() {
        launch(); ready(); tab(1); layout("live", list: true)
        check(tap(btnHas("كل القنوات")), "كل القنوات"); pause(1.5); layout("live-all", list: true)
        check(tap(btnHas("قناة 3")), "فتح قناة")
        check(wait(30) { self.str("key").hasPrefix("live:") && self.flag("playing") }, "القناة تشتغل (\(str("engine")))")
        pause(1.5); layout("live-channel", list: true)
        let k = str("key"); tap(btnHas("قناة 5"), 4)
        check(wait(20) { self.str("key") != k && self.flag("playing") }, "التبديل لقناة ثانية")
        pt(0.5, 0.16).tap(); pause(0.7)
        if tap(ident("arrow.up.left.and.arrow.down.right"), 4) {
            pause(2); check(flag("full"), "ملء الشاشة"); showControls(); layout("live-full", list: true)
        }
        closePlayer()
    }

    // MARK: 06 البحث

    func test06_Search() {
        launch(); ready()
        search("فيلم رقم 30", open: "رقم 30")
        tap(btn("رجوع"), 3); pause(1.5); check(num("path") == 0, "الرجوع للبحث"); layout("search-results", list: true)
        // فتح نتايج ورا بعض والكيبورد مفتوح: لازم كل ضغطة تفتح
        for (q, o) in [("Sintel", "Sintel"), ("Cosmos", "Cosmos"), ("Tears", "Tears"), ("Bunny", "Big Buck"), ("Sintel", "Sintel"), ("Elephants", "Elephants")] {
            search(q, open: o); tap(btn("رجوع"), 3); pause(1.6)
        }
        check(num("path") == 0 && Date().timeIntervalSince1970 - num("t") < 5, "رجعنا للبحث بعد ٦ مرات")
    }

    // MARK: 07 التحميلات

    func dl(_ k: String) -> String {
        ((st["downloads"] as? [[String: Any]])?.first { $0["key"] as? String == k }?["status"] as? String) ?? ""
    }
    func test07_Downloads() {
        launch(); ready()
        mode(["rate": 1_500_000]); search("Bunny", open: "Big Buck"); tap(btn("تحميل"))
        check(wait(8) { self.dl("movie:1002") == "running" }, "التحميل بدأ (\(dl("movie:1002")) \(str("dlerr")))"); pause(2)
        tap(btnHas("جار التحميل")); check(wait(6) { self.dl("movie:1002") == "paused" }, "إيقاف مؤقت"); pause(1)
        tap(btnHas("التحميل متوقف")); check(wait(60) { self.dl("movie:1002") == "done" }, "استكمال حتى النهاية (\(dl("movie:1002")) \(str("dlerr")))")
        mode(["media": "down", "api_down": true]); play()
        check(wait(15) { self.num("pos") > 0.5 }, "المحمّل يشتغل والسيرفر طافي (\(str("engine")))"); closePlayer()
        tap(btn("رجوع"), 3); pause(1.6)
        mode(["media": "403"]); search("Elephants", open: "Elephants"); tap(btn("تحميل"))
        wait(15) { ["failed", "done"].contains(self.dl("movie:1003")) }
        check(dl("movie:1003") == "failed", "تحميل مرفوض (403) = فشل، مو «محمل» (الحالة: \(dl("movie:1003")) \(str("dlerr")))")
        app.terminate(); mode(["rate": 1_500_000]); launch(); ready()
        check(dl("movie:1002") == "done", "المحمّل باقي بعد إعادة التشغيل")
        search("Elephants", open: "Elephants"); tap(btn("تحميل")); pause(4)
        note("بعد إعادة التشغيل: \(dl("movie:1003")) \(str("dlerr"))")
    }

    // MARK: 09 التدوير

    func test09_Rotation() {
        launch(); ready()
        XCUIDevice.shared.orientation = .landscapeLeft; pause(2); layout("home-land", list: true)
        XCUIDevice.shared.orientation = .portrait; pause(1.5)
        search("Sintel", open: "Sintel")
        XCUIDevice.shared.orientation = .landscapeLeft; pause(2); layout("details-land", list: true)
        play(); check(wait(25) { self.num("pos") > 0.5 }, "تشغيل أفقي")
        let k = num("pos"); showControls(); layout("player-land", list: true)
        let r = srvNum("media")
        for o in [UIDeviceOrientation.portrait, .landscapeRight, .portrait] { XCUIDevice.shared.orientation = o; pause(1.8) }
        check(num("pos") > k && flag("playing"), "التشغيل مستمر مع التدوير")
        check(srvNum("media") - r <= 1, "التدوير ما يعيد فتح البث (\(srvNum("media") - r) طلب)")
        closePlayer()
    }

    // MARK: 10 الحركات والسحب

    func test10_Gestures() {
        launch(); ready(); tab(2); pause(1)
        app.swipeUp(); pause(1.5)
        let ps = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Film Number'"))
        guard ps.firstMatch.waitForExistence(timeout: 8),
              let poster = ps.allElementsBoundByIndex.first(where: { $0.frame.minX >= 0 && $0.frame.maxX <= app.frame.width && $0.frame.minY > 120 && $0.frame.maxY < app.frame.height - 100 }) else { check(false, "بوستر ظاهر"); return }
        let title = poster.label, y0 = poster.frame.minY
        mark("open"); poster.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); pause(2.4); check(num("path") == 1, "فتح الصفحة")
        mark("cancel"); pt(0.5, 0.25).press(forDuration: 0.05, thenDragTo: pt(0.5, 0.36), withVelocity: 200, thenHoldForDuration: 0.4); pause(1.4)
        check(num("path") == 1, "سحبة ناقصة = ترجع الصفحة")
        mark("close"); pt(0.5, 0.2).press(forDuration: 0.05, thenDragTo: pt(0.5, 0.75), withVelocity: 900, thenHoldForDuration: 0); pause(1.8)
        check(num("path") == 0, "سحبة لتحت = إغلاق")
        let again = btn(title)
        check(again.exists && abs(again.frame.minY - y0) < 4, "مكان التمرير ما تغير (\(Int(y0)) → \(again.exists ? Int(again.frame.minY) : -1))")
        for _ in 0..<6 { if again.exists && again.isHittable { again.tap() }; pause(0.35); let b = btn("رجوع"); if b.exists && b.isHittable { b.tap() }; pause(0.5) }
        pause(1.5); if num("path") > 0 { tap(btn("رجوع"), 2); pause(1.4) }
        check(num("path") == 0 && app.state == .runningForeground, "فتح/إغلاق سريع متكرر (path=\(Int(num("path"))))"); perf("gestures")
    }

    // MARK: 11 المحركات

    func test11_Engines() {
        launch(["-enginePref", "mpv"]); ready(); tab(1); tap(btnHas("كل القنوات")); pause(1); tap(btnHas("قناة 3"))
        check(wait(30) { self.str("engine") == "mpv" && self.num("pos") > 0.5 }, "MPV: مباشر"); app.terminate()
        launch(); ready(); search("Tears", open: "Tears"); play()
        check(wait(30) { self.str("engine") == "mpv" && self.num("pos") > 0.5 }, "MPV: فيلم MKV")
        pause(1); check(num("audio") >= 2 && num("subs") >= 1, "مسارات الصوت (\(Int(num("audio")))) والترجمة (\(Int(num("subs"))))")
        showControls(); tap(btn("الإعدادات"), 4); pause(1); layout("player-options", list: true)
        pt(0.9, 0.85).tap(); pause(0.6); closePlayer()
    }

    // MARK: 12 الأعطال

    func test12_NetworkFailure() {
        launch(); ready(); mode(["media": "500"]); search("Cosmos", open: "Cosmos"); play()
        check(wait(75) { !self.str("failed").isEmpty }, "خطأ سيرفر = رسالة واضحة (\(str("failed")))"); mode([:]); closePlayer()
        play(); check(wait(30) { self.num("pos") > 1 }, "بعد ما يرجع السيرفر يشتغل")
        mode(["media": "cut"]); pause(3); mode([:])
        let p = num("pos"); check(wait(20) { self.num("pos") > p + 3 }, "انقطاع لحظي = يكمل"); closePlayer(); app.terminate()
        mode(["api_down": true, "media": "down"]); launch(); ready(); layout("offline-home")
    }

    // MARK: 13 ضغط

    func test13_Stress() {
        launch(); ready(); tab(2); app.swipeUp(); pause(1.2); perf("stress-start")
        let ps = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Film Number' OR label CONTAINS 'فيلم رقم'"))
        for i in 0..<12 {
            if let e = ps.allElementsBoundByIndex.first(where: { $0.isHittable && $0.frame.minY > 120 }) { e.tap(); pause(1.6); tap(btn("رجوع"), 3); pause(0.9) }
            if i % 4 == 3 { perf("details x\(i + 1)") }
        }
        search("Sintel", open: "Sintel")
        for i in 0..<5 { play(); wait(20) { self.num("pos") > 0.5 }; closePlayer(); perf("player x\(i + 1)") }
        check(app.state == .runningForeground && num("mem") < 700, "الذاكرة بعد الضغط \(Int(num("mem")))MB")
    }

    // MARK: 14 الخلفية

    func test14_Background() {
        launch(); ready(); search("Sintel", open: "Sintel"); play()
        check(wait(25) { self.num("pos") > 2 }, "تشغيل")
        XCUIDevice.shared.press(.home); pause(4); app.activate(); pause(2.5)
        let p = num("pos")
        check(wait(12) { self.num("pos") > p + 1 } || !flag("playing"), "الرجوع من الخلفية: الحالة سليمة (playing=\(flag("playing")) pos=\(f1(num("pos"))))")
        check(flag("full"), "المشغل باقي مفتوح"); closePlayer()
    }

    // MARK: 15 الإنجليزي

    func test15_Localization() {
        launch(lang: "en"); ready(); pause(3); layout("en-home", list: true)
        for (i, n) in [(1, "live"), (2, "movies"), (4, "search")] { tab(i); layout("en-\(n)", list: true) }
        search("Sintel", open: "Sintel"); layout("en-details", list: true)
        play(); wait(20) { self.num("pos") > 1 }; pt(0.5, 0.2).tap(); pause(0.8); layout("en-player", list: true)
        app.terminate(); launch(lang: "en"); ready(); tab(0)
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'settings'")).firstMatch); pause(1.5); layout("en-settings", list: true)
        app.swipeUp(); pause(1); layout("en-settings-2", list: true)
    }

    // MARK: 16 عزل الحسابات (بعد باقي الاختبارات: فيه سجل)

    func test16_Accounts() {
        launch(); ready(); let h = num("hcount"); check(h > 0, "الحساب الأول فيه سجل (\(Int(h)))")
        tab(0); tap(btn("الحساب والإعدادات")); pause(1.5); layout("settings", list: true)
        tap(btn("إضافة حساب")); let tf = app.textFields
        guard tf.firstMatch.waitForExistence(timeout: 8) else { check(false, "نافذة الإضافة"); return }
        fill(tf.element(boundBy: 0), "QA2"); fill(tf.element(boundBy: 1), "second")
        tap(btn("إظهار كلمة المرور")); pause(0.6)
        fill(tf.element(boundBy: 2), "test"); fill(tf.element(boundBy: 3), "http://127.0.0.1:8000\n")
        check(wait(90) { self.str("account") == "QA2" && self.num("movies") > 1000 && !self.flag("updating") }, "الحساب الثاني اشتغل"); pause(3)
        check(num("hcount") == 0, "سجل الحساب الثاني فاضي (\(Int(num("hcount"))))"); app.terminate()
        launch(); ready(); tab(0); tap(btn("الحساب والإعدادات")); pause(1.5)
        let m0 = (srv["api"] as? [String: Any])?["get_vod_streams"] as? Int ?? 0
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'QA'")).firstMatch.press(forDuration: 1.3); pause(1)
        tap(btn("استخدام هذا الحساب"))
        check(wait(60) { self.str("account") == "QA" && self.num("movies") > 1000 && !self.flag("loading") }, "الرجوع للحساب الأول"); pause(5)
        check(num("hcount") == h, "سجل الحساب الأول رجع كامل (\(Int(h)) → \(Int(num("hcount"))))")
        let m1 = (srv["api"] as? [String: Any])?["get_vod_streams"] as? Int ?? 0
        check(m1 - m0 <= 1, "تبديل الحساب ما يكرر طلب المكتبة (\(m1 - m0))")
    }

    // MARK: 17 التيزر (يوتيوب الحقيقي — معلومات فقط)

    func test17_Trailer() {
        launch(["-heroTrailer", "YES"]); ready(); pause(15); layout("trailer", list: true); perf("trailer")
        tab(1); pause(2); tab(0); pause(3); check(app.state == .runningForeground, "التيزر ما يطيح التطبيق"); perf("trailer-back")
    }
}
