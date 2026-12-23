import CryptoKit
import XCTest

/// رحلات المستخدم الآلية على المحاكي (مع ios/QA/mock_server.py — بيانات وهمية فقط).
/// كل تأكيد يعتمد على حالة التطبيق الفعلية (QAProbe) أو عداد السيرفر. ما تنحفظ ولا تنرفع أي لقطات: فحص الشكل يطلع نص بس.
/// الترتيب أبجدي: test01 يسجل الدخول والباقي يكمل على نفس الحساب.
final class QATests: XCTestCase {
    var app: XCUIApplication!
    var fails = 0
    let env = ProcessInfo.processInfo.environment
    var lang: String { env["QA_LANG"] ?? "ar" }
    /// الحساب الفعلي (من أسرار المستودع): ما نطبع أي نص من الشاشة، أرقام بس
    var live: Bool { env["QA_LIVE"] == "1" }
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
            + (login ? ["-qaLogin", live ? "\(env["QA_LIVE_SERVER"] ?? "")|\(env["QA_LIVE_USER"] ?? "")|\(env["QA_LIVE_PASS"] ?? "")" : "http://127.0.0.1:8000|test|test"] : [])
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
            if fails == 1, !live, app != nil, app.state == .runningForeground { layout("FAIL", list: true) }
            XCTFail(what, file: file, line: line)
        }
    }
    func note(_ s: String) { print("QA|INFO|\(name)|\(s)") }
    /// يصفر عداد التعليق (استعلامات الاختبار نفسها توقف الواجهة، فنقيس بس بفترة هادية بدونها)
    func quiet(_ label: String, _ s: Double, _ act: () -> Void) {
        FileManager.default.createFile(atPath: "/tmp/qa_reset", contents: Data()); pause(1.1)
        act(); pause(s); perf(label)
    }
    /// يطلب من الجهاز المضيف عينة لمكدس الواجهة للثواني الجاية (وين يروح الوقت) — SAMPLE=1 بخطة التشغيل
    func sample(_ l: String) { guard env["QA_SAMPLE"] == "1" else { return }; try? Data(l.utf8).write(to: URL(fileURLWithPath: "/tmp/qa_sample")); pause(0.6) }
    func perf(_ label: String) {
        note("PERF \(label): mem=\(Int(num("mem")))MB worstStall=\(Int(num("worst")))ms totalStall=\(Int(num("stall")))ms stalls=\(Int(num("stalls"))) | mainCPU max=\(f1(num("cpuMax")))ms sum=\(Int(num("cpuSum")))ms turns=\(Int(num("turns"))) >8.3=\(Int(num("over8"))) >16.7=\(Int(num("over16"))) >50=\(Int(num("over50"))) bodies=\(st["bodies"] as? [String: Int] ?? [:])")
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
    /// الأزرار تختفي لحالها بعد ثواني، والجهاز السحابي بطيء: لو ظاهرة من قبل نخفيها ونطلعها من جديد عشان المهلة تبدأ من أول
    func showControls() {
        for _ in 0..<3 {
            if btn("إغلاق").exists { pt(0.5, 0.2).tap(); pause(0.6) }
            if !btn("إغلاق").exists { pt(0.5, 0.2).tap() }
            if btn("إغلاق").waitForExistence(timeout: 2) { return }
        }
    }
    func closePlayer() {
        for _ in 0..<5 where !str("key").isEmpty { showControls(); tap(btn("إغلاق"), 3); wait(3) { self.str("key").isEmpty } }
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
        check(!btn("المزيد").exists, "أزرار صفحة الفيلم ما توصل لقارئ الشاشة والمشغل فوقها")
        pause(6)
        let before = num("pos"); pt(0.85, 0.42).doubleTap(); pause(3)
        check(num("pos") >= before + 9, "ضغطتين يمين = +10 (\(Int(before)) → \(Int(num("pos"))))")
        for _ in 0..<4 where !flag("paused") { showControls(); tap(ident("pause.fill"), 2); wait(2.5) { self.flag("paused") } }
        let q = num("pos"); pause(2)
        check(!flag("playing") && abs(num("pos") - q) < 0.6, "الإيقاف المؤقت")
        tap(btn("Info"), 3); pause(1.5); layout("player-info", list: true)
        tap(btn("Continue Watching"), 3); pause(1.2); layout("player-recent"); tap(btn("Continue Watching"), 3); pause(1)
        showControls(); tap(ident("play.fill"), 4)
        check(wait(6) { self.flag("playing") }, "الاستكمال")
        wait(45) { self.num("pos") > 42 }
        let t1 = Date(), last = num("pos"); closePlayer(); let gap = Date().timeIntervalSince(t1)          // الفيلم يمشي وأنت تقفل
        let saved = ((st["history"] as? [[String: Any]])?.first?["pos"] as? NSNumber)?.doubleValue ?? -1
        check(last > 40 && saved > last - 6 && saved < last + gap + 2, "الموضع محفوظ (\(Int(last)) → \(Int(saved))، الإغلاق أخذ \(Int(gap))ث)")
        note("NET media requests=\(srvNum("media") - r0) maxActive=\(srvNum("max_active")) overlapMs=\(srvNum("overlap_ms")) realOverlapMs=\(srvNum("real_overlap_ms")) ranges=\((srv["ranges"] as? [String])?.suffix(6) ?? [])")
        check(srvNum("real_overlap_ms") <= 50, "اتصال بث واحد بالسيرفر (تداخل فعلي \(srvNum("real_overlap_ms")) مللي ثانية)")
        layout("movie-resume", list: true)
        play()
        // (آخر ٦٠ ثانية = خلص الفيلم ويبدأ من أول، هذا تصميم التطبيق — والمقطع ١٢٠ ثانية)
        let from = saved < 58 ? saved : 0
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

    /// زر التصنيفات ← كل القنوات
    func allChannels() {
        check(tap(ident("liveCats")), "زر التصنيفات"); pause(1); check(tap(btnHas("كل القنوات")), "كل القنوات"); pause(0.6)
    }

    func test05_Live() {
        launch(); ready(); tab(1); layout("live", list: true)
        allChannels(); pause(1.5); layout("live-all", list: true)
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
        wait(45) { ["failed", "done"].contains(self.dl("movie:1003")) }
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

    // MARK: 31 إغلاق صفحة الفيلم: حركة وحدة لين البوستر، والرئيسية ظاهرة تحتها (اللقطات تنقاس هنا وما تنحفظ)

    /// اللقطة كشبكة رمادية ٤٤×٩٥
    func grid() -> [Int] {
        guard let c = XCUIScreen.main.screenshot().image.cgImage else { return [] }
        var b = [UInt8](repeating: 0, count: 44 * 95)
        let x = CGContext(data: &b, width: 44, height: 95, bitsPerComponent: 8, bytesPerRow: 44, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        x?.interpolationQuality = .medium; x?.draw(c, in: CGRect(x: 0, y: 0, width: 44, height: 95)); return b.map(Int.init)
    }
    /// نسبة الخانات المختلفة، بدون شريط الحالة. rows = جزء من الشاشة
    func differ(_ a: [Int], _ b: [Int], cols: [Int] = Array(0..<44), rows: Range<Double> = 0.07..<1) -> Double {
        guard a.count == 4180, b.count == 4180 else { return 1 }
        var n = 0, d = 0; for y in Int(rows.lowerBound * 95)..<Int(rows.upperBound * 95) { for x in cols { n += 1; if abs(a[y * 44 + x] - b[y * 44 + x]) > 14 { d += 1 } } }
        return Double(d) / Double(max(1, n))
    }
    func visiblePoster(_ ps: XCUIElementQuery) -> XCUIElement? { ps.allElementsBoundByIndex.first { $0.frame.minX >= 0 && $0.frame.maxX <= app.frame.width && $0.frame.minY > 130 && $0.frame.maxY < app.frame.height - 110 } }

    /// بوستر ظاهر كامل من صف بالرئيسية
    func shelfPoster(_ part: String) -> XCUIElement? {
        for _ in 0..<9 {
            let ps = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND NOT (label CONTAINS '.')", part))
            if let p = ps.allElementsBoundByIndex.first(where: { let f = $0.frame; return f.width < 170 && f.width > 70 && f.height > 120 && f.minX > 8 && f.maxX < app.frame.width - 8 && f.minY > 260 && f.maxY < app.frame.height - 120 }) { return p }
            pt(0.5, 0.75).press(forDuration: 0.05, thenDragTo: pt(0.5, 0.52), withVelocity: 500, thenHoldForDuration: 0.2); pause(0.9)
        }
        return nil
    }

    /// الإغلاق بحركة النظام لحالها. الحكم من فريمات التسجيل الفعلية (ios/QA/dismiss_frames.py) من بداية الحركة لين بعدها بثانية ونص
    func dismissTour(_ l: String) {
        launch(["-qaReset", "-qaBadge"], lang: l); ready(); pause(2)
        note("النسخة المشغلة: \(cmd("commit")) والمتوقعة \((env["QA_SHA"] ?? "").prefix(7))"); check(cmd("commit").hasSuffix(String((env["QA_SHA"] ?? "-").prefix(7))), "[\(l)] النسخة = نفس الـ commit")
        let back = l == "ar" ? "رجوع" : "Back", rtl = l == "ar"
        for (kind, part) in [("series", "Series "), ("movie", "Film Number")] {
            app.terminate(); launch(["-qaBadge"], lang: l); ready(); pause(1.5)
            guard let p = shelfPoster(part) else { check(false, "[\(l)] \(kind): بوستر ظاهر بالرئيسية"); continue }
            pause(1); let title = p.label, f = p.frame, home = grid()
            func open() { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.minY + f.height * 0.35)).tap(); check(wait(4) { self.num("path") == 1 }, "[\(l)] \(kind): انفتحت"); pause(2.4) }
            func shut(_ w: String, _ act: () -> Void) {
                let n = "\(l)_\(kind)_\(w)"; mark(n); act(); pause(2.3); mark("end_" + n)
                check(num("path") == 0, "\(n): انقفلت"); let g = app.buttons.matching(NSPredicate(format: "label == %@", title)).allElementsBoundByIndex.map(\.frame).contains { abs($0.minX - f.minX) < 1 && abs($0.minY - f.minY) < 1 && abs($0.width - f.width) < 1 }, d = differ(home, grid(), rows: 0.07..<0.88)
                check(g && d < 0.03, "\(n): نفس مكان التمرير والبوستر (فرق \(f1(d * 100))٪)")
            }
            open(); shut("back") { self.btn(back).tap() }
            open(); _ = cmd("slow", "0.3"); mark("\(l)_\(kind)_back_slowmo"); btn(back).tap(); pause(5); mark("end_\(l)_\(kind)_back_slowmo"); _ = cmd("slow", "1"); check(num("path") == 0, "[\(l)] \(kind): بطيء انقفلت")
            open(); shut("drag_slow") { self.pt(0.5, 0.2).press(forDuration: 0.05, thenDragTo: self.pt(0.5, 0.62), withVelocity: 300, thenHoldForDuration: 0.2) }
            open(); shut("drag_fast") { self.pt(0.5, 0.2).press(forDuration: 0.02, thenDragTo: self.pt(0.52, 0.65), withVelocity: 2600, thenHoldForDuration: 0) }
            open(); shut("drag_edge") { self.pt(rtl ? 0.995 : 0.005, 0.5).press(forDuration: 0.03, thenDragTo: self.pt(rtl ? 0.15 : 0.85, 0.52), withVelocity: 900, thenHoldForDuration: 0) }
            // سحبة ملغية: الصفحة ترجع كاملة وما ينتقل المسار
            open(); let full = grid(); pt(0.5, 0.25).press(forDuration: 0.05, thenDragTo: pt(0.5, 0.31), withVelocity: 120, thenHoldForDuration: 0.6); pause(1.5)
            let c = differ(full, grid()); check(num("path") == 1 && c < 0.06, "[\(l)] \(kind): الإلغاء رجع الصفحة كاملة (فرق \(f1(c * 100))٪)")
            // متمررة: السحب لفوق ما يقفلها، والزر يقفلها
            app.swipeUp(); pause(1); check(num("path") == 1, "[\(l)] \(kind): التمرير ما يقفل"); shut("back_scrolled") { self.btn(back).tap() }
            for _ in 0..<6 { app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.midX, dy: f.minY + f.height * 0.35)).tap(); pause(0.35); let b = btn(back); if b.exists { b.tap() }; pause(0.6) }
            pause(1.5); if num("path") > 0 { tap(btn(back), 2); pause(1.5) }; let d = differ(home, grid(), rows: 0.07..<0.88); check(num("path") == 0 && d < 0.03, "[\(l)] \(kind): ٦ مرات سريعة (فرق \(f1(d * 100))٪)")
        }
    }
    func test31_Dismiss() { dismissTour("ar") }
    func test32_DismissEnglish() { dismissTour("en") }

    // MARK: 43 تحديث القوائم

    func steps() -> [String] { cmd("steps").components(separatedBy: "|") }
    func api(_ k: String) -> Int { ((srv["api"] as? [String: Any])?[k] as? NSNumber)?.intValue ?? 0 }
    /// يصغر القوائم ثم يحدث، ويرجع الخطوات بعد ما يخلص
    func refresh(_ w: Double = 60) -> [String] { _ = cmd("netlog"); _ = cmd("update"); pause(0.7); wait(w) { !self.flag("updating") }; return steps() }

    func test43_Refresh() {
        mode([:]); launch(["-qaReset", "-qaLogin", "http://127.0.0.1:8000,http://localhost:8000|test|test"], login: false); ready(); pause(1)
        let full = steps().last ?? ""; note("المكتبة \(full)")
        _ = cmd("shrink"); var r = refresh(); check(r.last == full && r[1] == "100", "سليم: كل القوائم وصلت من السيرفر (\(r))"); pause(2); check(steps()[2] == "false", "النافذة تتقفل بعد النجاح")
        for (n, m) in [("127.0.0.1", 403), ("127.0.0.1", 401), ("127.0.0.1", 503), ("localhost", 404)] as [(String, Int)] {
            mode(["deny": n, "deny_code": m]); _ = cmd("shrink"); r = refresh(); check(r.last == full, "عنوان يرد \(m): العنوان الثاني كمل (\(r.last ?? "")) \(cmd("netlog"))"); pause(2)
        }
        // الاثنين واقفين: المحفوظ يبقى، والسبب يبان، والنافذة تبقى
        mode(["api_down": true]); r = refresh(); check(r.last == full && r[1] == "0" && r[2] == "true" && r[3].hasPrefix("3:") && r[3].contains("503"), "السيرفر واقف: المحفوظ باقي والتقدم ٠ والسبب واضح (\(r))")
        let retry = btnHas(lang == "ar" ? "إعادة المحاولة" : "Try Again"); check(retry.waitForExistence(timeout: 3), "زر إعادة المحاولة"); pause(3); check(steps()[2] == "true", "النافذة ما تتقفل لحالها")
        // المسلسلات بس فاشلة، ثم الإعادة تطلبها لحالها
        mode(["deny_action": "get_series"]); tap(retry); pause(0.7); wait(30) { !self.flag("updating") }; r = steps(); check(r[3].hasPrefix("2:") && r[4].hasPrefix("2:") && r[5].hasPrefix("3:") && r[1] == "66", "المسلسلات بس فشلت (\(r))")
        let live0 = api("get_live_streams"), ser0 = api("get_series"); mode([:]); tap(retry); pause(0.7); wait(30) { !self.flag("updating") }; r = steps()
        check(r[1] == "100" && api("get_live_streams") == live0 && api("get_series") == ser0 + 1, "الإعادة طلبت المسلسلات لحالها مرة وحدة (\(api("get_series") - ser0))"); pause(2)
        // 429: طلب واحد للتحديث كله
        mode(["deny": "", "deny_action": "get_live_streams", "deny_code": 429]); let m0 = api("get_vod_streams"), l0 = api("get_live_streams"); r = refresh(); check(api("get_live_streams") == l0 + 1 && api("get_vod_streams") == m0 && r.last == full, "429: طلب واحد وتوقفنا (\(r))")
        mode(["empty": true]); r = refresh(); check(r.last == full && r[3].hasPrefix("3:"), "رد فاضي ما يمسح المحفوظ (\(r))")
        // بعد كل الفشل: إعادة فتح التطبيق تلقى المكتبة كاملة
        app.terminate(); launch(login: false); check(wait(20) { self.num("movies") > 1000 }, "المحفوظ سليم بعد إعادة الفتح"); mode([:])
    }

    /// الحساب الفعلي: القوائم توصل من السيرفر فعلا (أرقام وأكواد بس)
    // MARK: 45–48 المزامنة، الدخول، الحلقات، وعزل الحسابات

    func syncStore() -> String { (try? String(contentsOf: URL(string: "http://127.0.0.1:8000/qa/sync")!, encoding: .utf8)) ?? "" }

    func test45_SyncPrivacy() {
        mode([:]); launch(["-qaReset"]); ready(); _ = cmd("seedHistory"); let w = cmd("syncWire")
        check(w.hasPrefix("5|true|true|false"), "الحمولة بدون روابط ومعها الصيغة (\(w))")
        _ = cmd("restoreDeleted"); pause(2); let s = syncStore()
        check(s.contains("movie:1200") && !s.contains("/movie/test/test/"), "الخادم وصله السجل بدون بيانات الدخول")
        check(cmd("historyLinks").hasPrefix("5|"), "السجل المحلي روابطه تنبني بالحساب بعد المزامنة (\(cmd("historyLinks")))")
        let b = cmd("backup"); check(b == "true|true|true", "النسخة الاحتياطية بدون بيانات الدخول (\(b))")
    }

    func test46_LoginRace() {
        mode(["auth0": "127.0.0.1", "login_slow": "localhost"]); launch(["-qaReset"], login: false); pause(3)
        var r = cmd("loginRace", "http://127.0.0.1:8000|http://localhost:8000")
        check(r == "ok|http://localhost:8000|http://localhost:8000", "عنوان يرد auth=0 أول: ما يفوز، والسليم يبقى للجلسة (\(r))")
        mode(["auth0": "127.0.0.1"]); r = cmd("loginRace", "http://127.0.0.1:8000"); check(r.hasPrefix("ERR|"), "كلهم رفضوا = خطأ (\(r))"); mode([:])
    }

    func test47_EpisodesAndPartial() {
        mode([:]); launch(["-qaReset"]); ready(); pause(1)
        mode(["no_episodes": true]); let e0 = cmd("eps", "50010"); mode([:]); let e1 = cmd("eps", "50010"); check(e0 == "0" && e1 == "10", "رد بدون حلقات ما ينحفظ: المرة الثانية توصل (\(e0) → \(e1))")
        // القائمة وصلت وأقسامها لا: ما نقول «نجح»، والإعادة تطلب الأقسام بس
        mode(["deny_action": "get_vod_categories", "deny_code": 500]); var r = refresh(); check(r[4].hasPrefix("3:") && r[2] == "true", "أقسام الأفلام فشلت: ناقص (\(r))")
        let v = api("get_vod_streams"), l = api("get_live_streams"); mode([:]); tap(btnHas(lang == "ar" ? "إعادة المحاولة" : "Try Again")); pause(0.7); wait(30) { !self.flag("updating") }; r = steps()
        check(r[1] == "100" && api("get_vod_streams") == v && api("get_live_streams") == l, "الإعادة ما نزلت المكتبة من جديد (\(r))")
    }

    func test48_AccountIsolation() {
        mode(["rate": 200_000]); launch(["-qaReset"]); ready(); _ = cmd("dlStart"); wait(15) { self.dlKB() > 0 }; let a = cmd("dlOwners")
        check(a.hasSuffix("=qa-main=true"), "التحميل باسم حسابه (\(a))"); let k = a.components(separatedBy: "@").first ?? ""
        check(cmd("add", "SEC|second|test", 90) == "ok", "حساب ثاني"); wait(90) { !self.flag("updating") }
        check(cmd("dlItem", k).hasPrefix("-|"), "نفس الرقم بالحساب الثاني مو محمل (\(cmd("dlItem", k)))"); check(cmd("dlOwners").hasSuffix("=false"), "تحميل الأول باقي بالقائمة")
        _ = cmd("dlRemove"); _ = cmd("removeAcc", "SEC"); mode([:])
    }

    /// بطاقة المتابعة: ⓘ وأول خيار بالقائمة يفتحون التفاصيل بدون تشغيل، وباقي البطاقة يكمل
    func test49_ContinueInfo() {
        mode([:]); launch(["-qaReset"]); ready(); _ = cmd("seedHistory"); pause(1)
        let i = app.buttons["cwInfo"].firstMatch; check(wait(10) { i.exists }, "زر التفاصيل ظاهر")
        check(i.frame.width >= 44 && i.frame.height >= 44, "مساحة اللمس ٤٤ (\(i.frame.size))")
        i.tap(); pause(2); check(!i.isHittable && !flag("full") && str("key").isEmpty, "التفاصيل انفتحت بدون تشغيل"); layout("cw-details")
    }

    /// واي فاي فقط: ينتظر بدون ما يفشل، ويكمل لحاله، واللي وقفته بيدك ما يكمل
    func test50_WifiOnly() {
        mode(["rate": 200_000]); launch(["-qaReset"]); ready(); check(cmd("wifiOnly") == "true", "الافتراضي واي فاي فقط")
        _ = cmd("wifi", "up"); _ = cmd("dlStart"); wait(15) { self.dlKB() > 100 }
        _ = cmd("wifi", "down"); pause(2); let kb = dlKB(); check(cmd("dlState").hasPrefix("paused") && kb > 0, "ينتظر واللي نزل باقي (\(cmd("dlState")))")
        _ = cmd("wifi", "up"); check(wait(15) { self.dlKB() > kb }, "يكمل لحاله من مكانه")
        _ = cmd("wifi", "down"); pause(1); _ = cmd("wifiOnly", "0"); check(wait(15) { self.cmd("dlState").hasPrefix("running") }, "التغيير يتطبق على اللي ينتظر")
        _ = cmd("wifiOnly", "1"); pause(1); check(cmd("dlState").hasPrefix("paused"), "والعكس يوقفه")
        _ = cmd("dlPause"); _ = cmd("wifi", "up"); pause(3); check(cmd("dlState").hasPrefix("paused"), "الموقف باليد ما يكمل لحاله")
        _ = cmd("dlRemove"); mode([:])
    }

    func test44_LiveRefresh() throws {
        try XCTSkipUnless(live)
        launch(["-qaReset"]); check(wait(240) { self.num("movies") > 50 && !self.flag("updating") && !self.flag("loading") }, "الدخول والتحديث الأول"); note("الأول: \(steps()) || \(cmd("netlog"))"); pause(3)
        for (n, gap) in [("بعدها على طول", 2.0), ("بعد سكون ٨٠ث", 80), ("بعد الخلفية", 0)] {
            if gap == 0 { XCUIDevice.shared.press(.home); pause(40); app.activate(); pause(2) } else { pause(gap) }
            _ = cmd("shrink"); let r = refresh(200), c = (r.last ?? "").components(separatedBy: ",").compactMap(Int.init)
            check(r[1] == "100" && c.count == 3 && c.allSatisfy { $0 > 100 }, "\(n): \(r) || \(cmd("netlog"))"); pause(4)
        }
        _ = cmd("removeAcc", "QA")
    }

    // MARK: 11 المحركات

    func test11_Engines() {
        launch(["-enginePref", "mpv"]); ready(); tab(1); allChannels(); pause(1); tap(btnHas("قناة 3"))
        check(wait(30) { self.str("engine") == "mpv" && self.num("pos") > 0.5 }, "MPV: مباشر"); app.terminate()
        launch(); ready(); search("Tears", open: "Tears"); play()
        check(wait(30) { self.str("engine") == "mpv" && self.num("pos") > 0.5 }, "MPV: فيلم MKV")
        pause(1); check(num("audio") >= 2 && num("subs") >= 1, "مسارات الصوت (\(Int(num("audio")))) والترجمة (\(Int(num("subs"))))")
        showControls(); check(tap(btn("الإعدادات"), 4), "إعدادات المشغل تنفتح"); pause(1); layout("player-options", list: true)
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

    // MARK: أوامر داخل التطبيق (QAHooks)

    func cmd(_ c: String, _ a: String = "", _ w: Double = 25) -> String {
        let id = Int(Date().timeIntervalSince1970 * 1000) % 1_000_000_000
        try? JSONSerialization.data(withJSONObject: ["id": id, "cmd": c, "arg": a]).write(to: URL(fileURLWithPath: "/tmp/qa_cmd.json"), options: .atomic)
        guard wait(w, { ((self.st["cmd"] as? [String: Any])?["id"] as? Int) == id }) else { return "TIMEOUT" }
        return (st["cmd"] as? [String: Any])?["r"] as? String ?? "?"
    }
    var np: [String: Any] { st["np"] as? [String: Any] ?? [:] }
    func npNum(_ k: String) -> Double { (np[k] as? NSNumber)?.doubleValue ?? -99 }
    func npFlag(_ k: String) -> Bool { np[k] as? Bool ?? false }

    // MARK: 20 ترحيل كلمات المرور إلى Keychain

    func test20_Keychain() {
        launch(["-qaReset"]); ready()
        var a = cmd("accounts"); check(a.contains("|true|0|1|1|"), "حساب جديد: كلمة المرور بالـ Keychain وما فيه نص صريح (\(a))")
        let ids = a.components(separatedBy: "|").last!; let seeded = cmd("seedHistory"); check((Int(seeded) ?? 0) >= 5, "سجل فيه ٥ عناصر (\(seeded))"); pause(1); let h = num("hcount"), fav = "movie:1000"
        if cmd("fav", fav) == "false" { _ = cmd("favDuringSync", fav) }
        // نسخة قديمة بحسابين
        check(cmd("seedPlain") == "2", "تجهيز حالة النسخة القديمة (حسابين نص صريح)"); a = cmd("accounts"); note("قبل الترحيل: \(a)")
        app.terminate(); launch(); ready(); a = cmd("accounts")
        check(a.hasPrefix("2|true|0|2|1|") && a.contains(ids), "الترحيل: حسابين بكلماتهم، صفر نص صريح، ونفس أرقام الحسابات (\(a))")
        check(num("hcount") == h && cmd("fav", fav) == "true", "السجل والمفضلة باقين (\(Int(h)) → \(Int(num("hcount"))))")
        app.terminate(); launch(); ready(); check(cmd("accounts").hasPrefix("2|true|0|2|1|"), "إعادة التشغيل: نفس الحالة بدون ترحيل ثاني")
        a = cmd("historyLinks"); check(a == "\(Int(h))|\(Int(h))", "روابط السجل: كاملة بالذاكرة ومقنعة بالجهاز (\(a))")
        // انقطع بالنص
        _ = cmd("seedPlain", "half"); app.terminate(); launch(); ready(); a = cmd("accounts")
        check(a.hasPrefix("2|true|0|2|1|"), "ترحيل انقطع بالنص يكمل (\(a))")
        // Keychain يرفض
        _ = cmd("seedPlain"); app.terminate(); launch(["-qaKeychainFail"]); ready(); a = cmd("accounts")
        check(a.hasPrefix("2|true|2|0|0|"), "Keychain يرفض: الحسابات تشتغل والنص القديم ما ينمسح (\(a))")
        app.terminate(); launch(); ready(); a = cmd("accounts"); check(a.hasPrefix("2|true|0|2|1|"), "Keychain رجع: الترحيل يكمل (\(a))")
        // تعديل وحذف وتبديل
        check(cmd("editPass", "S3cret/P+w d") == "ok", "تعديل كلمة المرور"); wait(60) { !self.flag("updating") }; a = cmd("accounts"); check(a.hasPrefix("2|true|0|2|1|"), "الجديدة بالـ Keychain (\(a))")
        check(cmd("editPass", "test") == "ok", "ترجيع كلمة المرور"); wait(60) { !self.flag("updating") }
        check(cmd("open", "QA-B") == "ok" && wait(40) { self.str("account") == "QA-B" && self.num("movies") > 1000 }, "التبديل للحساب الثاني")
        check(cmd("removeAcc", "QA-B") == "gone", "حذف الحساب يمسح كلمة مروره"); a = cmd("accounts"); check(a.hasPrefix("1|true|0|1|"), "باقي حساب واحد (\(a))")
        // جهاز رجع من نسخة بدون Keychain
        _ = cmd("dropKeychain"); app.terminate(); launch(login: false)
        check(wait(20) { self.flag("needPass") }, "بدون Keychain: يطلب كلمة المرور"); pause(1); layout("need-password", list: true)
        tap(btn("إظهار كلمة المرور")); pause(0.5); let pf = app.textFields.element(boundBy: 2); pf.tap(); pause(0.5); pf.typeText("test\n"); pause(0.5); app.typeText("\n")
        check(wait(60) { !self.flag("needPass") && self.num("movies") > 1000 && !self.flag("updating") }, "يكتبها مرة ويرجع كل شي"); check(num("hcount") == h, "السجل باقي (\(Int(num("hcount"))))")
    }

    // MARK: 21 كلمة المرور ما تبقى بأي ملف

    func test21_NoLeaks() {
        launch(); ready()
        let secret = "S3cret/P+w d"
        check(cmd("add", "LEAK|leak|\(secret)", 60) == "ok", "حساب بكلمة مرور فيها رموز (/ + مسافة)"); check(wait(90) { self.num("movies") > 20000 && !self.flag("updating") }, "المكتبة")
        search("Sintel", open: "Sintel"); play(); check(wait(30) { self.num("pos") > 1 }, "الرابط المرمز يشتغل"); wait(20) { self.num("pos") > 34 }; closePlayer()
        tap(btn("تحميل")); wait(8) { self.dl("movie:1000") == "running" }; pause(1.5); tap(btnHas("جار التحميل")); pause(1.5)
        XCUIDevice.shared.press(.home); pause(3); app.activate(); pause(2)
        let r = cmd("scan", secret, 40); check(r.hasSuffix("|clean"), "ما فيه كلمة مرور بأي ملف (\(r))")
        check(cmd("mask") == "true|true|true|true", "الروابط تتقنع وترجع، والرموز مرمزة، ورابط الخادم القديم يتحول (\(cmd("mask")))")
        check(cmd("backup") == "true|true|true", "نسخة بدون بيانات الحساب: ما فيها كلمة المرور وترجع تشتغل (\(cmd("backup")))")
        app.terminate(); launch(); ready(); search("Sintel", open: "Sintel"); play(); check(wait(30) { self.num("pos") > 1 }, "بعد إعادة التشغيل السجل يشتغل"); closePlayer()
        check(cmd("removeAcc", "LEAK") == "gone", "حذف الحساب")
    }

    // MARK: 22 شاشة القفل مع MPV

    func test22_NowPlaying() {
        launch(); ready(); search("Sintel", open: "Sintel"); play()
        check(wait(30) { self.str("engine") == "mpv" && self.num("pos") > 1 }, "MPV"); pause(1)
        check((np["title"] as? String ?? "").contains("Sintel") && npNum("dur") > 100 && npNum("rate") == 1, "الاسم والمدة والحالة (\(np["title"] ?? "") \(Int(npNum("dur")))ث rate=\(npNum("rate")))")
        check(wait(8) { self.npFlag("art") }, "الصورة"); check(npFlag("seekOn") && Int(npNum("targets")) == 8, "الأزرار مسجلة مرة وحدة (\(Int(npNum("targets"))))")
        let p = num("pos"); check(abs(npNum("pos") - p) < 20, "الوقت")
        _ = cmd("remote", "pause"); check(wait(4) { !self.flag("playing") && self.npNum("rate") == 0 }, "إيقاف من شاشة القفل")
        _ = cmd("remote", "pause"); pause(1); check(!flag("playing"), "أمر إيقاف مكرر ما يعكس الحالة")
        _ = cmd("remote", "play"); check(wait(6) { self.flag("playing") && self.npNum("rate") == 1 }, "تشغيل من شاشة القفل")
        _ = cmd("seek", "60"); check(wait(12) { self.num("pos") >= 59 && self.num("pos") < 75 && self.npNum("pos") >= 58 }, "القفزة توصل للشاشة (\(Int(npNum("pos"))))")
        // مكالمة وسحب السماعة (نفس إشعارات النظام)
        _ = cmd("interrupt", "began"); check(wait(4) { !self.flag("playing") }, "مكالمة = يوقف"); _ = cmd("interrupt", "ended"); check(wait(6) { self.flag("playing") }, "خلصت = يكمل")
        _ = cmd("interrupt", "unplug"); check(wait(4) { !self.flag("playing") }, "سحب السماعة = يوقف"); _ = cmd("interrupt", "began"); _ = cmd("interrupt", "ended"); pause(2); check(!flag("playing"), "وقفه المستخدم قبل المكالمة = يبقى موقوف")
        // بالخلفية: الصوت يكمل
        _ = cmd("remote", "play"); wait(6) { self.flag("playing") }; XCUIDevice.shared.press(.home); pause(2); let b = num("pos"); pause(4); check(num("pos") > b + 2 && npNum("rate") == 1, "بالخلفية: الصوت والوقت يمشون (\(f1(b)) → \(f1(num("pos"))))"); app.activate(); pause(2)
        closePlayer(); check((np["title"] as? String ?? "x").isEmpty && Int(npNum("targets")) == 0, "الإغلاق ينظف شاشة القفل (\(np["title"] ?? "") \(Int(npNum("targets"))))")
        tap(btn("رجوع"), 3); pause(1.5); search("Series 2", open: "Series 2"); play(); check(wait(30) { self.num("pos") > 0.5 }, "حلقة"); pause(1)
        check(!(np["artist"] as? String ?? "").isEmpty && npFlag("nextOn"), "الحلقة: اسم المسلسل والموسم، وزر التالية (\(np["title"] ?? "") / \(np["artist"] ?? ""))"); closePlayer()
        app.terminate(); launch(); ready(); tab(1); allChannels(); pause(1); tap(btnHas("قناة 3")); check(wait(30) { self.str("key").hasPrefix("live:") && self.flag("playing") }, "قناة (\(str("engine")))"); pause(1)
        check(!npFlag("seekOn") && !npFlag("nextOn"), "المباشر: أزرار التقديم مقفلة"); _ = cmd("stop"); check(wait(4) { self.str("key").isEmpty && Int(self.npNum("targets")) == 0 }, "إيقاف القناة ينظف شاشة القفل")
    }

    // MARK: 23 الإصلاحات اللي كانت مراجعة كود بس

    func test23_StaticFixes() {
        launch(); ready()
        // A04
        mode(["api_latency": 1.5]); check(cmd("add", "SEC|second|test", 90) == "ok", "حساب ثاني بمكتبة مختلفة"); wait(90) { !self.flag("updating") }; _ = cmd("open", "QA", 60); mode(["api_latency": 1.5])
        check(cmd("switchDuringUpdate", "SEC", 90) == "ok", "A04 تبديل والتحديث شغال"); wait(60) { !self.flag("updating") && !self.flag("loading") }; pause(3); mode([:])
        var r = cmd("libs"); check(r.hasPrefix("SEC|") && r.contains("|1500|") && r.contains("SECOND"), "A04 القوائم لصاحبها (\(r))")
        _ = cmd("open", "QA", 60); r = cmd("libs"); check(r.hasPrefix("QA|") && !r.contains("SECOND"), "A04 الحساب الأول نظيف (\(r))"); _ = cmd("removeAcc", "SEC")
        // A06 / A07
        mode(["sync_latency": 2]); r = cmd("favDuringSync", "movie:1004"); mode([:]); pause(5)
        let favs = (((try? Data(contentsOf: URL(string: "http://127.0.0.1:8000/qa/sync")!)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] })?["favs"] as? [String: Any])?["movie:1004"] as? [String: Any]
        check(r == "busy=true" && favs?["on"] as? Bool == true, "A06 تغيير وقت المزامنة يوصل السيرفر (\(r) \(favs ?? [:]))")
        // A16 / A18 / A32 / A08
        r = cmd("bigImage", "a"); check(r == "267x400", "A16 بوستر ٢٠٠٠×٣٠٠٠ ينفك مصغر (\(r))")
        mode(["img": "500"]); let e = cmd("bigImage", "b"); mode([:]); r = cmd("bigImage", "b"); check(e == "nil" && r == "267x400", "A16 صورة فشلت ترجع بعد ما يصلح السيرفر (\(e) → \(r))")
        r = cmd("tmdbFill"); let left = Int(r.components(separatedBy: "|")[0]) ?? 0; check(left > 4000 && left <= 6000 && r.hasSuffix("true"), "A18 الذاكرة تنقص ربع مو كلها (\(r))")
        check(cmd("notify") == "true", "A32 مستقبل التنبيهات معين من الإقلاع")
        r = cmd("guide", "", 60); check((Int(r) ?? 0) > 0, "A08 الدليل تحمل (\(r) برنامج)"); perf("guide-load")
        // A13
        search("Sintel", open: "Sintel"); play(); check(wait(30) { self.num("pos") > 1 }, "تشغيل"); _ = cmd("seekStorm"); pause(5); let p = num("pos"); pause(2.5)
        check(num("pos") > p + 1.5 && p >= 44 && p < 70, "A13 بعد ٨ قفزات ورا بعض الشريط يمشي (\(f1(p)) → \(f1(num("pos"))))"); closePlayer()
        r = cmd("restoreDeleted"); check(r == "true|true", "A07 المسترجع يبقى بعد المزامنة (\(r))")
        // A17: الكاش فضى والبوسترات ظاهرة
        app.terminate(); launch(); ready(); tab(2); app.swipeUp(); pause(3)
        let b0 = avgColor(); _ = cmd("purgeImages"); pause(1.5); app.swipeUp(velocity: 200); app.swipeDown(velocity: 200); pause(1.5); let b1 = avgColor(); note("A17 لون البوسترات قبل \(b0) وبعد \(b1)")
        check(Double(b1.sat) > Double(b0.sat) * 0.6, "A17 البوسترات ما تصير رمادية بعد ما يفضى الكاش")
    }

    /// متوسط لون نص الشاشة (الصورة بالذاكرة بس، ما تنحفظ)
    func avgColor() -> (lum: Int, sat: Int) {
        guard let cg = XCUIScreen.main.screenshot().image.cgImage else { return (0, 0) }
        var px = [UInt8](repeating: 0, count: 32 * 64 * 4)
        let c = CGContext(data: &px, width: 32, height: 64, bitsPerComponent: 8, bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(cg, in: CGRect(x: 0, y: 0, width: 32, height: 64))
        var l = 0, s = 0
        for i in stride(from: 32 * 4 * 16, to: 32 * 4 * 52, by: 4) { let v = [Int(px[i]), Int(px[i + 1]), Int(px[i + 2])]; l += v.reduce(0, +) / 3; s += v.max()! - v.min()! }
        return (l / (32 * 36), s / (32 * 36))
    }

    // MARK: 24 حذف حساب وقائمة الحلقة وكلمات البحث

    func test24_Interactions() {
        launch(); ready(); tab(0); tap(btn("الحساب والإعدادات")); pause(1.5)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'QA'")).firstMatch
        lang == "ar" ? row.swipeRight() : row.swipeLeft(); pause(0.8); tap(btn("حذف"), 3); pause(1); layout("delete-confirm", list: true)
        check(cmd("accounts").hasPrefix("1|"), "A21 السحبة ما تحذف قبل التأكيد"); check(app.alerts.firstMatch.exists || app.sheets.firstMatch.exists || btn("إلغاء").exists, "A21 يطلع تأكيد"); tap(btn("إلغاء"), 2); pause(0.8)
        check(cmd("accounts").hasPrefix("1|"), "A21 الإلغاء يبقي الحساب"); app.terminate()
        launch(); ready(); search("Series 2", open: "Series 2"); app.swipeUp(); pause(1.5)
        let dots = app.buttons.matching(NSPredicate(format: "label CONTAINS 'خيارات' OR label CONTAINS 'المزيد' OR identifier == 'ellipsis'")).allElementsBoundByIndex.filter { $0.isHittable }
        if let d = dots.first { d.tap(); pause(1.2); check(str("key").isEmpty, "A22 «···» ما تشغل الحلقة"); layout("episode-menu", list: true); pt(0.5, 0.08).tap(); pause(0.8) } else { layout("episode-menu-miss", list: true); check(false, "A22 زر «···» ظاهر") }
        app.terminate(); launch(); ready()
        search("Cosmos", open: "Cosmos"); tap(btn("رجوع"), 3); pause(1.6); let x = btn("مسح"); if x.exists { x.tap() }; pause(1.2)
        check(app.staticTexts["Cosmos"].exists || btnHas("Cosmos").exists, "A29 الكلمة انحفظت بالأخيرة بدون ضغط «بحث»"); layout("search-recent", list: true)
    }

    // MARK: 25 التحميل: انقطاع، نقص، تكرار

    func test25_DownloadFaults() {
        launch(extraBg); ready()
        mode(["rate": 1_200_000]); search("Cosmos", open: "Cosmos"); tap(btn("تحميل")); check(wait(12) { self.dl("movie:1005") == "running" }, "بدأ (\(dl("movie:1005")) \(str("dlerr")))"); pause(2)
        let m0 = srvNum("media"); mode(["kill": true, "media": "down"]); pause(6); note("وقت الانقطاع: \(dl("movie:1005")) \(str("dlerr"))"); mode(["rate": 3_000_000])
        check(wait(90) { self.dl("movie:1005") == "done" }, "انقطع السيرفر ورجع: يكمل لحاله (\(dl("movie:1005")) \(str("dlerr")))"); note("طلبات التحميل بعد الانقطاع: \(srvNum("media") - m0)")
        mode(["media": "down", "api_down": true]); play(); check(wait(15) { self.num("pos") > 0.5 }, "المحمّل يشتغل بدون سيرفر"); closePlayer(); mode([:]); tap(btn("رجوع"), 3); pause(1.5)
        // بالخلفية ثم إغلاق بالقوة
        mode(["rate": 1_000_000]); search("Tears", open: "Tears"); tap(btn("تحميل")); check(wait(12) { self.dl("movie:1001") == "running" }, "تحميل ثاني"); pause(2)
        XCUIDevice.shared.press(.home); pause(6); app.activate(); pause(2); note("بعد الخلفية: \(dl("movie:1001")) \((st["downloads"] as? [[String: Any]])?.first ?? [:])")
        app.terminate(); mode(["rate": 3_000_000]); launch(extraBg); ready(); pause(5)
        let s = dl("movie:1001"); check(["running", "paused", "done"].contains(s), "بعد الإغلاق: حالة سليمة (\(s))")
        if s == "paused" { search("Tears", open: "Tears"); tap(btnHas("التحميل متوقف")) }; check(wait(60) { self.dl("movie:1001") == "done" }, "يكمل للنهاية (\(dl("movie:1001")))")
    }
    var extraBg: [String] { env["QA_BG"] == "1" ? ["-qaBackground"] : [] }

    // MARK: 26 ضغط: ٢٠ فيلم، ٢٠ مسلسل، ١٠ تشغيل، ١٠ تدوير، تبويبات

    func test26_Endurance() {
        launch(); ready(); pause(4); perf("start"); let m0 = num("mem")
        for (t, pred, tag) in [(2, "label CONTAINS 'Film Number' OR label CONTAINS 'فيلم رقم'", "movies"), (3, "label BEGINSWITH 'Series' OR label BEGINSWITH 'مسلسل '", "series")] {
            tab(t); app.swipeUp(); pause(1.2); let ps = app.buttons.matching(NSPredicate(format: pred)); var n = 0
            for i in 0..<20 { if let e = ps.allElementsBoundByIndex.first(where: { $0.isHittable && $0.frame.minY > 140 && $0.frame.width < 200 && $0.frame.height > 60 }) { e.tap(); pause(1.3); if num("path") > 0 { n += 1; tap(btn("رجوع"), 3); pause(0.9) } }; if i % 5 == 4 { perf("\(tag) x\(i + 1)") } }
            check(n >= 18, "\(tag): فتح وإغلاق \(n)/20"); let base = num("mem"); pause(5); note("MEM \(tag) بعد الهدوء \(Int(base)) → \(Int(num("mem")))")
        }
        search("Sintel", open: "Sintel"); var play10: [Int] = []
        for _ in 0..<10 { play(); wait(20) { self.num("pos") > 0.5 }; closePlayer(); pause(1); play10.append(Int(num("mem"))) }; note("MEM playback x10 \(play10)")
        play(); wait(20) { self.num("pos") > 0.5 }; var still: [Int] = []; for _ in 0..<10 { pause(1.4); still.append(Int(num("mem"))) }; note("MEM playing, no rotation x10 \(still)"); closePlayer(); pause(1)
        play(); wait(20) { self.num("pos") > 0.5 }; let r0 = srvNum("media"); var rot: [Int] = []
        for i in 0..<10 { XCUIDevice.shared.orientation = i % 2 == 0 ? .landscapeLeft : .portrait; pause(1.4); rot.append(Int(num("mem"))) }; note("MEM rotation x10 \(rot)")
        check(srvNum("media") - r0 <= 1, "١٠ تدويرات بدون إعادة فتح البث"); closePlayer(); tap(btn("رجوع"), 3); pause(1)
        app.terminate(); launch(); ready(); for i in 0..<15 { tab(i % 5) }; perf("tabs x15")
        check(play10.suffix(5).max()! - play10.prefix(5).max()! < 40, "الذاكرة ما تكبر مع تكرار التشغيل (\(play10))"); note("MEM start=\(Int(m0))")
    }

    // MARK: 27 شغل الواجهة وقت الحركات (وقت المعالج، مو سرعة رسم المحاكي)

    func test27_MotionCost() {
        launch(); ready(); pause(3)
        let bar = (0..<5).map { app.tabBars.buttons.element(boundBy: $0).frame }, o = app.coordinate(withNormalizedOffset: .zero)
        for i in [1, 2, 3, 4, 0, 2] { sample("tab-\(i)"); quiet("tab-\(i)", 2) { o.withOffset(CGVector(dx: bar[i].midX, dy: bar[i].midY)).tap() } }
        tab(2); app.swipeUp(); pause(2)
        let ps = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Film Number'"))
        guard let e = ps.allElementsBoundByIndex.first(where: { $0.isHittable && $0.frame.minY > 140 }) else { check(false, "بوستر"); return }
        let c = CGVector(dx: e.frame.midX, dy: e.frame.midY), z = app.coordinate(withNormalizedOffset: .zero)
        sample("open"); quiet("open", 2.5) { z.withOffset(c).tap() }
        quiet("dragCancel", 1.2) { pt(0.5, 0.25).press(forDuration: 0.05, thenDragTo: pt(0.5, 0.36), withVelocity: 120, thenHoldForDuration: 0.3) }
        quiet("dragLong", 1.2) { pt(0.5, 0.2).press(forDuration: 0.05, thenDragTo: pt(0.5, 0.36), withVelocity: 60, thenHoldForDuration: 0.2) }
        quiet("detailsScroll", 1) { for _ in 0..<3 { pt(0.5, 0.8).press(forDuration: 0.03, thenDragTo: pt(0.5, 0.3)) }; for _ in 0..<4 { pt(0.5, 0.35).press(forDuration: 0.03, thenDragTo: pt(0.5, 0.85)) } }
        if num("path") == 0 { quiet("reopen", 2.5) { z.withOffset(c).tap() } }
        quiet("dragClose", 1.8) { pt(0.5, 0.2).press(forDuration: 0.05, thenDragTo: pt(0.5, 0.7), withVelocity: 500, thenHoldForDuration: 0) }
        check(num("path") == 0, "الإغلاق بالسحب"); search("Sintel", open: "Sintel")
        let b = playButton.frame; sample("playerOpen"); quiet("playerOpen", 4) { z.withOffset(CGVector(dx: b.midX, dy: b.midY)).tap() }; check(wait(20) { self.num("pos") > 0.5 }, "تشغيل")
        quiet("playerDragCancel", 1.2) { pt(0.5, 0.3).press(forDuration: 0.05, thenDragTo: pt(0.5, 0.39), withVelocity: 100, thenHoldForDuration: 0.3) }; check(!str("key").isEmpty, "سحبة ناقصة: المشغل يبقى")
        quiet("playerDragClose", 1.8) { pt(0.5, 0.3).press(forDuration: 0.05, thenDragTo: pt(0.5, 0.75), withVelocity: 700, thenHoldForDuration: 0) }; check(wait(4) { self.str("key").isEmpty }, "سحبة كاملة: يقفل")
    }

    // MARK: 28 وصول: خط كبير، تباين، زجاج معتم

    func test28_Accessibility() {
        launch(); ready(); note("contrast=\(flag("contrast"))"); pause(2); layout("ax-home", list: true); tab(2); layout("ax-movies"); tab(4); layout("ax-search")
        search("Sintel", open: "Sintel"); layout("ax-details", list: true); play(); wait(20) { self.num("pos") > 1 }; showControls(); layout("ax-player", list: true); pt(0.5, 0.2).tap(); pause(1)
        check(btn("إظهار أزرار التشغيل").exists || btn("إخفاء أزرار التشغيل").exists, "A23 زر إظهار الأزرار موجود لقارئ الشاشة"); closePlayer()
        if #available(iOS 17, *) { tap(btn("رجوع"), 3); pause(1); var nA = 0; defer { note("AUDIT issues=\(nA)") }; do { try app.performAccessibilityAudit(for: [.sufficientElementDescription, .hitRegion]) { i in nA += 1; self.note("AUDIT \(i.auditType.rawValue) \(i.compactDescription) | \(i.element?.label.prefix(30) ?? "")"); return true } } catch { note("AUDIT err \(error)") } }
    }

    // MARK: 29 فحص الشكل بمدقق آبل على كل شاشة (تباين، قص، لمس، وصف) — نص فقط

    func audit(_ screen: String) {
        var out: [String: Int] = [:], ex: [String] = []
        let kinds: [(XCUIAccessibilityAuditType, String)] = [(.contrast, "contrast"), (.textClipped, "clipped"), (.hitRegion, "hit"), (.sufficientElementDescription, "desc")]
        for (t, n) in kinds {
            do { try app.performAccessibilityAudit(for: t) { i in
                out[n, default: 0] += 1
                if ex.count < 14, let e = i.element, e.exists, let x = try? e.snapshot() { let f = x.frame; ex.append("\(n):\(x.label.prefix(24))[\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))]") }
                return true
            } } catch { out["err-" + n] = 1 }
        }
        note("AUDIT \(screen) \(out) \(ex)")
    }
    func test29_VisualAudit() {
        launch(); ready(); pause(3); audit("home"); app.swipeUp(); pause(1.5); audit("home-shelves")
        for (i, n) in [(1, "live"), (2, "movies"), (3, "series"), (4, "search")] { tab(i); pause(1.5); audit(n) }
        tab(1); allChannels(); pause(1.5); audit("live-list"); tab(0)
        app.swipeDown(); pause(0.5); app.swipeDown(); pause(1); tap(btn("الحساب والإعدادات")); pause(1.5); audit("settings"); layout("settings")
        for (l, n) in [("سجل المشاهدة", "history"), ("التحميلات", "downloads"), ("النسخة الاحتياطية", "backup")] { if tap(btnHas(l), 3) { pause(1.2); audit(n); layout(n); app.navigationBars.buttons.firstMatch.tap(); pause(1) } }
        app.terminate(); launch(); ready()
        search("Sintel", open: "Sintel"); audit("movie"); app.swipeUp(); pause(1); audit("movie-2"); app.swipeDown(); app.swipeDown(); pause(1); if num("path") == 0 { search("Sintel", open: "Sintel") }
        play(); wait(20) { self.num("pos") > 1 }; showControls(); audit("player"); closePlayer(); tap(btn("رجوع"), 3); pause(1.5)
        search("Series 2", open: "Series 2"); audit("series-page"); app.swipeUp(); pause(1); audit("episodes")
        check(app.state == .runningForeground, "فحص الشكل كمل")
    }

    // MARK: 40 الحساب الفعلي: تشغيل واحد بكل مرة، وراحة بين كل تشغيل

    // MARK: 30 دورة التحميل كاملة (المحرك الفعلي وجلسة الخلفية الفعلية): فيلم وحلقة

    func dlItem(_ k: String) -> (st: String, got: Int, total: Int, why: String) { let p = cmd("dlItem", k).components(separatedBy: "|"); return p.count >= 4 ? (p[0], Int(p[1]) ?? -1, Int(p[2]) ?? -1, p[3]) : ("-", -1, -1, "-") }
    func req() -> [Int] { ((srv["ranges"] as? [String]) ?? []).compactMap { $0.components(separatedBy: "bytes=").dropFirst().first?.components(separatedBy: "-").first.flatMap { Int($0) } } }
    func hash(_ f: String) -> String { SHA256.hash(data: (try? Data(contentsOf: URL(fileURLWithPath: "/tmp/qa-media/\(f)"))) ?? Data()).prefix(8).map { String(format: "%02x", $0) }.joined() }

    func test30_Downloads() {
        launch(extraBg); ready(); mode(["rate": 700_000]); let k = "movie:1005"
        // يبدأ فورا من الزر نفسه
        search("Cosmos", open: "Cosmos"); if dl(k) != "" { _ = cmd("dlRemove"); pause(1) }
        let t0 = Date(); tap(btn("تحميل")); check(wait(10) { self.dlItem(k).got > 0 }, "فيلم: وصل أول بايت بعد \(f1(Date().timeIntervalSince(t0)))ث"); let a = dlItem(k); pause(3); let b = dlItem(k)
        check(b.got > a.got && b.total > 1_000_000, "التقدم يمشي (\(a.got / 1024) → \(b.got / 1024) من \(b.total / 1024)KB)")
        // إيقاف واستكمال من نفس البايت (السيرفر بدون ETag)
        _ = cmd("dlPause"); pause(1.5); let c = dlItem(k), m0 = srvNum("media"); pause(2); check(srvNum("media") == m0 && c.st == "paused", "الإيقاف يقفل الاتصال عند \(c.got)")
        _ = cmd("dlResume"); wait(12) { self.srvNum("media") > m0 }; check(req().last == c.got, "الاستكمال من نفس البايت (\(c.got) / \(req().last ?? -1))")
        pause(1); for _ in 0..<4 { _ = cmd("dlPause"); _ = cmd("dlResume") }; pause(3); check(dlItem(k).st == "running" && dlItem(k).got >= c.got, "إيقاف واستكمال سريع ×٤")
        // انقطاع السيرفر
        let d0 = dlItem(k).got; mode(["kill": true, "media": "down"]); pause(5); let o = dlItem(k); note("وقت الانقطاع: \(o)"); check(o.st != "running" || o.why != "-", "الانقطاع يبان بسبب واضح (\(o.why))"); mode(["rate": 700_000])
        check(wait(45) { self.dlItem(k).got > d0 + 200_000 }, "رجع السيرفر: يكمل لحاله من مكانه (\(d0) → \(dlItem(k).got))")
        // المشاهدة: توقف التحميل، وبعد إغلاق المشغل يكمل لحاله
        search("Tears", open: "Tears"); play(); check(wait(30) { self.num("pos") > 0.5 }, "المشاهدة تشتغل والتحميل شغال"); let w = dlItem(k); check(w.st == "paused", "التحميل ينتظر المشاهدة (\(w.why))"); pause(2); check(dlItem(k).got == w.got, "ما يحمل وقت المشاهدة")
        closePlayer(); check(wait(20) { self.dlItem(k).got > w.got }, "بعد إغلاق المشغل يكمل لحاله (\(w.got) → \(dlItem(k).got))"); check(srvNum("real_overlap_ms") < 50, "ما انفتح اتصالين مع بعض (تداخل \(srvNum("real_overlap_ms")) مللي)")
        // حلقة وراه: تنتظر دورها ثم تبدأ
        let ep = cmd("dlEpisode"); pause(1); let q = dlItem(ep); note("الحلقة وهي تنتظر: \(q)"); check(q.st == "paused" && dlItem(k).st == "running", "اتصال واحد: الحلقة تنتظر الفيلم")
        // بالخلفية: النظام يكمل
        if env["QA_BG"] == "1" { let n = srvNum("media"); XCUIDevice.shared.press(.home); check(wait(25) { self.srvNum("media") > n }, "بالخلفية: النظام استلم الباقي من \(req().last ?? -1)"); let s0 = srvNum("bytes"); pause(6); check(srvNum("bytes") > s0 + 1_000_000, "بالخلفية: البيانات تنزل (\((srvNum("bytes") - s0) / 1024)KB بـ ٦ث)"); app.activate(); pause(2) }
        mode(["rate": 6_000_000]); check(wait(90) { self.dlItem(k).st == "done" }, "الفيلم خلص (\(dlItem(k)))"); check(cmd("dlHash", k) == hash("movie.mp4"), "الملف مطابق لملف السيرفر بالضبط")
        check(wait(60) { self.dlItem(ep).st == "done" }, "الحلقة بدأت لحالها وخلصت (\(dlItem(ep)))"); check(cmd("dlHash", ep) == hash("episode.mp4"), "ملف الحلقة مطابق"); note("السجل: \(cmd("dlTrace").suffix(2200))")
        // أوفلاين
        mode(["media": "down", "api_down": true]); for x in [k, ep] { _ = cmd("dlPlay", x); check(wait(15) { self.num("pos") > 0.5 }, "\(x) يشتغل بدون سيرفر"); _ = cmd("stop"); pause(1.5) }
        // إغلاق التطبيق بنص التحميل وفتحه
        mode(["rate": 700_000]); _ = cmd("dlRemove"); pause(1); app.terminate(); launch(extraBg); ready(); search("Cosmos", open: "Cosmos"); tap(btn("تحميل")); wait(15) { self.dlItem(k).got > 1_500_000 }; let g = dlItem(k).got; app.terminate(); pause(2); launch(extraBg); ready()
        check(wait(25) { self.dlItem(k).got > g }, "انقفل التطبيق بالقوة وانفتح: يكمل من مكانه (\(g) → \(dlItem(k).got)، طلب من \(req().last ?? -1))"); _ = cmd("dlRemove"); pause(1.5)
        // سيرفر ما يرسل الحجم، وسيرفر ما يدعم Range
        mode(["rate": 4_000_000, "nolen": true, "norange": true]); let ep2 = cmd("dlEpisode"); pause(1); let u = dlItem(ep2); check(u.got > 0 && u.total <= 0 || u.st == "done", "بدون حجم: البايتات تبان (\(u))"); check(wait(40) { self.dlItem(ep2).st == "done" } && cmd("dlHash", ep2) == hash("episode.mp4"), "بدون حجم: خلص ومطابق"); _ = cmd("dlRemove"); pause(1)
        mode(["rate": 1_200_000, "norange": true]); let e3 = cmd("dlEpisode"); pause(1); _ = cmd("dlPause"); pause(1); _ = cmd("dlResume"); check(wait(40) { self.dlItem(e3).st == "done" } && cmd("dlHash", e3) == hash("episode.mp4"), "سيرفر بدون Range: يعيد من أول ويخلص صح"); _ = cmd("dlRemove"); pause(1)
        // رفض: ما يبقى ٠٪ للأبد
        mode(["media": "403"]); let e4 = cmd("dlEpisode"); check(wait(6) { self.dlItem(e4).why != "-" }, "الرفض يبان فورا (\(dlItem(e4)))"); check(wait(45) { self.dlItem(e4).st == "failed" }, "ثم يوقف برسالة (\(dlItem(e4)))"); mode([:]); _ = cmd("dlResume"); check(wait(30) { self.dlItem(e4).st == "done" }, "إعادة المحاولة تشتغل"); _ = cmd("dlRemove"); pause(1)
        check(cmd("dlFiles").isEmpty || !cmd("dlFiles").contains(".part"), "ما فيه بقايا (\(cmd("dlFiles")))")
    }

    func dlKB() -> Int { Int(cmd("dlState").components(separatedBy: "|").last?.replacingOccurrences(of: "KB", with: "") ?? "") ?? 0 }

    /// التحميل الفعلي بجلسة الخلفية الفعلية وبالحساب الفعلي: قبل المشاهدة وبعدها
    func test42_LiveBackgroundSession() throws {
        try XCTSkipUnless(live)
        launch(["-qaBackground"]); check(wait(240) { self.num("movies") > 50 && !self.flag("updating") && !self.flag("loading") }, "الدخول")
        note("المقارنة: \(cmd("bgBench", "", 200))"); pause(4)
        _ = cmd("dlStart"); let t0 = Date(); let ok = wait(40) { self.dlKB() > 0 }; note("قبل المشاهدة: \(ok) أول بايت بعد \(f1(Date().timeIntervalSince(t0)))ث \(cmd("dlState")) \(str("dlerr"))"); check(ok, "التحميل يبدأ فعلا")
        _ = cmd("dlRemove"); pause(4)
        if cmd("openVod", "m:0:mkv") == "ok" { pause(4); play(); check(wait(40) { self.num("pos") > 1 }, "تشغيل"); pause(4); closePlayer(); pause(1)
            _ = cmd("dlTrace"); _ = cmd("dlStart"); let t1 = Date(); let k = wait(40) { self.dlKB() > 0 }; note("بعد المشاهدة: \(k) \(f1(Date().timeIntervalSince(t1)))ث \(cmd("dlState")) \(str("dlerr"))"); check(k, "التحميل يبدأ بعد المشاهدة") }
        // إيقاف واستكمال على السيرفر الفعلي، ثم الخلفية بجلسة النظام
        wait(60) { self.dlKB() > 60_000 }; _ = cmd("dlPause"); pause(2); let a = dlKB(); _ = cmd("dlResume"); wait(20) { self.dlKB() > a }; let b = dlKB(); check(b >= a, "الاستكمال من مكانه (\(a) → \(b) KB)")
        XCUIDevice.shared.press(.home); pause(30); app.activate(); pause(3); let c = dlKB(); note("بعد ٣٠ث بالخلفية: \(cmd("dlState"))"); pause(5); check(dlKB() > b, "كمل بالخلفية وبعد الرجوع (\(b) → \(c) → \(dlKB()) KB)")
        note("السجل: \(cmd("dlTrace").suffix(2400))"); _ = cmd("dlRemove"); pause(3)
        // حلقة كاملة لين تخلص وتشتغل من الجهاز
        let ep = cmd("dlEpisode", "", 60); if ep != "none", ep != "TIMEOUT" { let t2 = Date(); check(wait(20) { self.dlItem(ep).got > 0 }, "حلقة: بدأت"); check(wait(420) { ["done", "failed"].contains(self.dlItem(ep).st) } && dlItem(ep).st == "done", "حلقة كاملة: \(dlItem(ep)) بـ \(Int(Date().timeIntervalSince(t2)))ث"); _ = cmd("dlPlay", ep); check(wait(20) { self.num("pos") > 1 }, "الحلقة تشتغل من الجهاز"); _ = cmd("stop"); note("السجل: \(cmd("dlTrace").suffix(900))") }
        _ = cmd("dlRemove"); _ = cmd("removeAcc", "QA")
    }

    func test40_LiveAccount() throws {
        try XCTSkipUnless(live)
        launch(); let t0 = Date()
        check(wait(240) { self.num("movies") > 50 && self.num("channels") > 50 && !self.flag("updating") && !self.flag("loading") }, "الدخول وتحميل المكتبة (\(f1(Date().timeIntervalSince(t0)))ث: قنوات \(Int(num("channels")))، أفلام \(Int(num("movies")))، مسلسلات \(Int(num("series"))))")
        _ = cmd("trace"); note("الصيغ: \(cmd("exts")) tmdb=\(flag("tmdb"))"); pause(4); perf("live-home")
        app.terminate(); pause(2); launch(); check(wait(30) { self.num("movies") > 50 }, "الفتح الثاني من الجهاز"); note("PERF library \(f1(num("libAt")))s firstFrame \(f1(num("firstFrame")))s"); pause(4); perf("live-relaunch")

        func vod(_ what: String, _ kind: String, _ ext: String) {
            var ok = false
            for n in 0..<3 where !ok {
                guard cmd("openVod", "\(kind):\(n):\(ext)") == "ok" else { note("\(what): ما فيه"); return }
                pause(4); _ = cmd("trace"); let t = Date(); play()
                if wait(35, { self.num("pos") > 0.5 && self.flag("playing") }) {
                    ok = true; note("\(what) TRACE \(cmd("trace"))"); let p = num("pos"), s = f1(Date().timeIntervalSince(t)); pause(10)
                    check(num("pos") > p + 7, "\(what): الوقت يمشي فعلا (\(f1(p)) → \(f1(num("pos")))، بدأ بعد \(s)ث، \(str("engine")))"); note("\(what): \(str("start")) | \(str("detail")) | صوت \(Int(num("audio"))) ترجمة \(Int(num("subs"))) مدة \(Int(num("dur")))")
                    if num("dur") > 900 {
                        let t1 = Date(); _ = cmd("seek", "600"); let hit = wait(40) { self.num("pos") > 601 && self.num("pos") < 660 && self.flag("playing") }
                        check(hit, "\(what): القفزة للدقيقة ١٠ (\(f1(Date().timeIntervalSince(t1)))ث، pos=\(Int(num("pos"))))"); pause(4); let last = num("pos"); closePlayer(); pause(5)
                        play(); check(wait(35) { self.num("pos") > last - 8 && self.num("pos") < last + 40 && self.flag("playing") }, "\(what): يكمل من مكانه (\(Int(last)) → \(Int(num("pos"))))")
                    }
                    perf(what)
                } else { note("\(what) رقم \(n): ما بدأ خلال ٣٥ث (\(str("failed").isEmpty ? "بدون رسالة" : "رسالة خطأ"))") }
                if !str("key").isEmpty { closePlayer() }; tap(btn("رجوع"), 3); pause(5)
            }
            if !ok { check(false, "\(what): ولا واحد من ٣ بدأ") }
        }
        for n in [0, 2] { note("سرعة آخر الملف \(n): \(cmd("tailBench", "\(n)", 150))"); pause(4) }
        vod("فيلم mp4", "m", "mp4"); vod("فيلم mkv", "m", "mkv"); vod("حلقة", "s", "")

        var good = 0
        for i in [0, 20, 60, 120] where good < 2 {
            guard cmd("playLive", "\(i)") == "ok" else { continue }
            let t = Date(); if wait(25, { self.flag("playing") }) { let p = num("pos"); pause(8); if num("pos") > p + 4 { good += 1; note("قناة: بدأت بعد \(f1(Date().timeIntervalSince(t) - 8))ث \(str("start"))") } } else { note("قناة \(i): ما بدأت") }
            if good == 1 { _ = cmd("nextLive"); pause(2); note("التبديل للي بعدها: \(wait(25) { self.flag("playing") })") }
            _ = cmd("stop"); pause(5)
        }
        check(good >= 1, "القنوات تشتغل (\(good))")
        _ = cmd("dlStart"); pause(8); let d1 = cmd("dlState"); _ = cmd("dlPause"); pause(3); let d2 = cmd("dlState"); _ = cmd("dlResume"); pause(6); let d3 = cmd("dlState"); _ = cmd("dlRemove"); pause(2)
        check(d1.hasPrefix("running") && !d1.hasSuffix("|0KB") && d2.hasPrefix("paused") && d3.hasPrefix("running"), "التحميل: بدأ \(d1) ← وقف \(d2) ← كمل \(d3)")
        // MPV إجباري (المحركات ورا بعض)
        app.terminate(); pause(5); launch(["-enginePref", "mpv"]); wait(30) { self.num("movies") > 50 }; pause(3)
        for i in [0, 20, 60] { _ = cmd("playLive", "\(i)"); let ok = wait(25) { self.flag("playing") && self.str("engine") == "mpv" }; note("MPV مباشر \(i): \(ok) \(str("start"))"); _ = cmd("stop"); pause(5); if ok { check(true, "MPV: مباشر"); break } }
        let u = env["QA_LIVE_PASS"] ?? "?"; let r = cmd("scan", u, 60); check(r.hasSuffix("|clean"), "كلمة المرور الفعلية مو محفوظة بأي ملف (\(String(r.components(separatedBy: "|").last ?? "").replacingOccurrences(of: "[0-9]{4,}", with: "#", options: .regularExpression)))")
        check(cmd("removeAcc", "QA") == "gone", "حذف الحساب من جهاز الاختبار")
    }
}
