import Foundation
import Network
import Observation

/// حالة التطبيق كلها (حسابات، قوائم المحتوى، السجل، المفضلة)
@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    // MARK: الحسابات
    private(set) var accounts: [Account] = []
    private(set) var currentId: String = ""
    var current: Account? { accounts.first { $0.id == currentId } ?? accounts.first }
    private(set) var api: Xtream?

    // MARK: المحتوى (يتحمل مرة وحدة ويبقى بالذاكرة)
    var liveCats: [Category] = [] { didSet { contentRev &+= 1 } }
    var channels: [Channel] = [] { didSet { contentRev &+= 1 } }
    var movieCats: [Category] = [] { didSet { contentRev &+= 1 } }
    var movies: [Vod] = [] { didSet { contentRev &+= 1 } }
    var seriesCats: [Category] = [] { didSet { contentRev &+= 1 } }
    var seriesList: [Vod] = [] { didSet { contentRev &+= 1 } }
    /// يزيد مع كل تغيير بالقوائم: الرفوف والبحث والأقسام تنحسب من جديد (العدد لحاله ما يكفي: ممكن ينضاف فيلم وينشال فيلم)
    private(set) var contentRev = 0
    var loading = false
    var error: String?

    // MARK: تحديث القوائم بعداد (المباشر ← الأفلام ← المسلسلات)
    struct UpdStep: Identifiable {
        let id: Int; let title: String; let unit: String
        var state = 0            // 0 بالانتظار، 1 يتحدث، 2 خلص، 3 تعذر
        var frac = 0.0
        var bytes: Int64 = 0
        var count = 0
        var why = ""             // سبب الفشل (state = 3)
    }
    var updSteps: [UpdStep] = [
        UpdStep(id: 0, title: String(localized: "البث المباشر"), unit: String(localized: "unit.channels", defaultValue: "قناة")),
        UpdStep(id: 1, title: String(localized: "الأفلام"), unit: String(localized: "unit.movies", defaultValue: "فيلم")),
        UpdStep(id: 2, title: String(localized: "المسلسلات"), unit: String(localized: "unit.series", defaultValue: "مسلسل"))]
    private(set) var updating = false
    /// أول دخول: صفحة كاملة
    var updFull = false
    /// من الإعدادات: نافذة منبثقة (تقدر تخفيها والتحديث يكمل)
    var updPopup = false
    var updTotal: Int { Int(updSteps.map { $0.state == 2 ? 1 : $0.state == 3 ? 0 : $0.frac }.reduce(0, +) / 3 * 100) }      // اللي فشل ما ينحسب تقدم
    /// خلص وفيه شي ما تحدث: النافذة تبقى مع السبب وزر «إعادة المحاولة»
    var updFailed: Bool { !updating && updSteps.contains { $0.state == 3 } }

    // MARK: التحديث التلقائي للقوائم (الإعدادات): كل كم يوم، 0 = إيقاف — الافتراضي كل يوم
    var autoUpdateDays: Int = UserDefaults.standard.object(forKey: "autoUpdDays") as? Int ?? 1 {
        didSet { UserDefaults.standard.set(autoUpdateDays, forKey: "autoUpdDays") }
    }
    private func markUpdated(_ acc: String) { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "lastUpd:\(acc)") }
    /// جا موعد التحديث؟ (أول مرة: نعتبر المحفوظ جديد)
    private func autoDue(_ acc: String) -> Bool {
        guard autoUpdateDays > 0 else { return false }
        let last = UserDefaults.standard.double(forKey: "lastUpd:\(acc)")
        if last == 0 { markUpdated(acc); return false }
        return Date().timeIntervalSince1970 - last >= Double(autoUpdateDays) * 86_400
    }

    /// أقسام ما وصلت بآخر تحديث (0 المباشر، 1 الأفلام، 2 المسلسلات) — محفوظة لكل حساب: نطلبها لحالها بعدين، مو المكتبة كلها
    private func missing(_ acc: String) -> Set<Int> { Set(UserDefaults.standard.array(forKey: "missing:\(acc)") as? [Int] ?? []) }
    private func setMissing(_ v: Set<Int>, _ acc: String) {
        if v.isEmpty { UserDefaults.standard.removeObject(forKey: "missing:\(acc)") } else { UserDefaults.standard.set(v.sorted(), forKey: "missing:\(acc)") }
    }
    @ObservationIgnored private var lastRetry = Date.distantPast
    /// رجع النت أو رجعت للتطبيق: نكمل الناقص بس (مرة بالدقيقة بالكثير)
    func retryMissing() {
        guard let id = current?.id, !missing(id).isEmpty || (channels.isEmpty && movies.isEmpty && !loading), !updating, Date().timeIntervalSince(lastRetry) > 60 else { return }
        lastRetry = Date()
        Task { await loadAll() }
    }
    /// التطبيق كان بالخلفية أو تبدلت الشبكة: الاتصالات المفتوحة غالبا ماتت
    func reconnect() { InfoCache.forgetFailures(); if let api { Task { await api.freshConnections(); retryMissing() } } }

    // الجلب والترتيب والشعارات بالخلفية (آلاف العناصر: كانت بخطوات التحديث على الواجهة)
    nonisolated private static func fetchLive(_ api: Xtream, _ p: Xtream.Progress? = nil) async throws -> [Channel] {
        let l = try await api.liveStreams(progress: p)
        return ChannelLogos.apply(l, fresh: true)
    }
    nonisolated private static func fetchVods(_ api: Xtream, series: Bool, _ p: Xtream.Progress? = nil) async throws -> [Vod] {
        let l = try await (series ? api.series(progress: p) : api.movies(progress: p))
        return l.sorted { $0.added > $1.added }
    }

    /// أول دخول بعد تسجيل الحساب
    func firstUpdate() { updFull = true; Task { await runUpdate() } }
    /// زر "تحديث المحتوى" بالإعدادات
    func popupUpdate() { updPopup = true; if !updating { Task { await runUpdate() } } }

    /// يعيد اللي فشل بس (اللي تحدث ما ينطلب مرة ثانية)
    func retryUpdate() { if !updating { Task { await runUpdate(retry: true) } } }

    func runUpdate(retry: Bool = false) async {
        guard !updating else { return }
        // كلمة المرور ما انقرت وقت الفتح (Keychain مقفل)؟ نقراها الحين بدل ما نطلب بكلمة فاضية
        if current?.password.isEmpty == true { unlockAccounts(); await loadAll() }
        guard let api, let acc = current, !updating else { updFull = false; return }
        updating = true
        // غيّرت الحساب والتحديث شغال؟ قوائم الحساب القديم ما تنحط على الجديد
        let mine = { @MainActor [weak self] in self?.current?.id == acc.id }
        for i in updSteps.indices where !retry || updSteps[i].state != 2 { updSteps[i] = UpdStep(id: i, title: updSteps[i].title, unit: updSteps[i].unit) }
        stopRest = nil
        if !retry { gotCount = [:] }
        // القائمة أول ثم أقسامها (طلب واحد بالمرة). وصلت القائمة وفشلت أقسامها = تنحفظ، والخطوة «ما كملت»، وإعادة المحاولة تطلب الأقسام بس
        await step(0, had: !channels.isEmpty) { @MainActor [weak self] p in
            guard let self else { return 0 }
            if self.gotCount[0] == nil {
                let v = try await Self.fetchLive(api, p)
                guard mine() else { return v.count }
                if !v.isEmpty { self.channels = v; self.gotCount[0] = v.count }
            }
            let c = try await api.liveCategories()
            guard mine() else { return self.gotCount[0] ?? 0 }
            if !c.isEmpty { self.liveCats = c } else if !self.liveCats.isEmpty { throw XError.noCategories }
            return self.gotCount[0] ?? 0
        }
        for (i, series) in [(1, false), (2, true)] {
            await step(i, had: !(series ? seriesList : movies).isEmpty) { @MainActor [weak self] p in
                guard let self else { return 0 }
                if self.gotCount[i] == nil {
                    let v = try await Self.fetchVods(api, series: series, p)
                    guard mine() else { return v.count }
                    if !v.isEmpty { if series { self.seriesList = v } else { self.movies = v }; self.gotCount[i] = v.count }
                }
                let c = try await api.vodCategories(series: series)
                guard mine() else { return self.gotCount[i] ?? 0 }
                if !c.isEmpty { if series { self.seriesCats = c } else { self.movieCats = c } }
                else if !(series ? self.seriesCats : self.movieCats).isEmpty { throw XError.noCategories }
                return self.gotCount[i] ?? 0
            }
        }
        updating = false
        guard current?.id == acc.id else {
            // الحساب الجديد انتظر هالتحديث (loadAll ما تشتغل والتحديث شغال): نحمل قوائمه الحين
            updFull = false; updPopup = false
            await loadAll()
            return
        }
        let bad = Set(updSteps.filter { $0.state == 3 }.map(\.id)), failed = !bad.isEmpty
        setMissing(bad, acc.id)
        // ناقص؟ اللي فشل محفوظ إنه ناقص وينطلب لحاله. ولو ما وصل شي أبدا: التحديث التلقائي يحاول الفتحة الجاية
        if bad.count < 3 { markUpdated(acc.id); saveContent(acc.id, series: !bad.contains(2)) }
        if failed { return }                         // تبقى مفتوحة: السبب وإعادة المحاولة
        // خلص: الصفحة الكاملة تدخلك التطبيق، والنافذة تتقفل بعد لحظة
        try? await Task.sleep(for: .milliseconds(updFull ? 500 : 1200))
        guard !updating else { return }
        updFull = false; updPopup = false
    }

    /// [had]: عندنا قائمة محفوظة. رد فاضي وقتها = فشل، مو «٠»
    private func step(_ i: Int, had: Bool, _ load: @escaping (@escaping Xtream.Progress) async throws -> Int) async {
        guard updSteps[i].state != 2 else { return }          // إعادة المحاولة: هذي تحدثت
        // السيرفر رفض الدخول نفسه أو يطلب نهدأ: الباقي بيرد نفس الرد، فما نكرر الطلبات
        if let w = stopRest { updSteps[i].state = 3; updSteps[i].why = w; return }
        updSteps[i].state = 1
        let p: Xtream.Progress = { [weak self] v in
            Task { @MainActor in
                guard let self, self.updSteps[i].state == 1 else { return }
                // التنزيل = 90% من الخطوة. لو السيرفر ما قال الحجم: تقريب يقرب من 90% بالتدريج
                let f = v >= 0 ? v : 1 - exp(v / 4_000_000)
                self.updSteps[i].bytes = Int64(abs(v >= 0 ? 0 : v))
                self.updSteps[i].frac = min(0.9, max(self.updSteps[i].frac, f * 0.9))
            }
        }
        do {
            let n = try await load(p)
            if n == 0, had { updSteps[i].state = 3; updSteps[i].why = String(localized: "السيرفر أرسل قائمة فاضية"); return }
            updSteps[i].count = n; updSteps[i].frac = 1; updSteps[i].state = 2
        } catch {
            updSteps[i].state = 3; updSteps[i].why = whyFailed(error)
            switch error { case XError.badLogin, XError.noPassword, XError.http(401), XError.http(403), XError.http(429): stopRest = updSteps[i].why; default: break }
        }
    }
    @ObservationIgnored private var stopRest: String?
    /// قوائم وصلت بهالتحديث (كم عنصر): إعادة المحاولة ما تطلبها مرة ثانية
    @ObservationIgnored private var gotCount: [Int: Int] = [:]
    /// نسخة بالجهاز للمرة الجاية (بالخلفية). قسم ناقص يبقى مكتوب إنه ناقص (missing)
    private func saveContent(_ acc: String, series: Bool = true) {
        if series { InfoCache.seriesChanged(); DetailsView.forgetSeries() }          // ممكن نزلت حلقات جديدة: الصفحة تسأل من جديد أول ما تنفتح
        guard !(channels.isEmpty && movies.isEmpty && seriesList.isEmpty) else { return }
        let c = ContentCache(liveCats: liveCats, channels: channels, movieCats: movieCats, movies: movies, seriesCats: seriesCats, seriesList: seriesList)
        let file = ContentCache.url(acc)
        ChannelLogos.markDone(acc)
        Task.detached(priority: .utility) { ContentCache.write(c, file) }
    }

    // MARK: السجل والمفضلة (لكل حساب لحاله)
    private(set) var history: [HistoryItem] = []
    private(set) var favs: Set<String> = []

    init() {
        (accounts, lockedPass) = AccountStore.load()
        CredentialCleanup.run()
        currentId = UserDefaults.standard.string(forKey: "current") ?? ""
        if let a = current { open(a) }
        refreshChannelLogos()
        net.pathUpdateHandler = { [weak self] p in
            let now = p.status == .satisfied ? p.availableInterfaces.first?.name ?? "net" : nil
            Task { @MainActor in self?.netChanged(now) }
        }
        net.start(queue: .global(qos: .utility))
    }
    @ObservationIgnored private let net = NWPathMonitor()
    /// الشبكة الحالية (واي فاي/جوال)، nil = مقطوع
    @ObservationIgnored private var netNow: String?
    @ObservationIgnored private var netKnown = false
    private func netChanged(_ now: String?) {
        let old = netNow; netNow = now
        guard netKnown else { netKnown = true; return }          // أول خبر = الوضع الحالي بس
        if now != nil, now != old { reconnect() }
    }

    /// حسابات كلمة مرورها في Keychain بس ما انقرت (الجهاز لسا مقفل بعد إعادة تشغيله)
    @ObservationIgnored private var lockedPass: Set<String> = []
    /// رجعت للتطبيق: نقرا اللي ما قدرنا نقراه
    func unlockAccounts() {
        guard !lockedPass.isEmpty else { return }
        for i in accounts.indices where lockedPass.contains(accounts[i].id) {
            guard case .found(let p) = Secrets.read(accounts[i].id) else { continue }
            accounts[i].password = p; lockedPass.remove(accounts[i].id)
            if accounts[i].id == currentId { open(accounts[i]); Task { await loadAll() } }
        }
    }
    /// حساب بدون كلمة مرور (الجوال رجع من نسخة غير مشفرة): نطلبها بدل ما يفشل كل شي بصمت
    var needsPassword: Account? {
        guard let a = current, a.password.isEmpty, !lockedPass.contains(a.id) else { return nil }
        return a
    }

    private func saveAccounts() {
        AccountStore.save(accounts, locked: lockedPass)
        UserDefaults.standard.set(currentId, forKey: "current")
    }

    func open(_ a: Account) {
        // آخر تغييرات السجل (مؤجلة ثانية) تنحفظ للحساب القديم قبل ما نبدل — كانت تضيع مع التبديل السريع
        if historySave != nil { flushHistory() }
        // حساب أو سيرفر ثاني: كل اللي بالذاكرة من القديم ينشال (نفس الرقم عند مزود ثاني عمل ثاني)
        if let old = api?.acc, old.id != a.id || old.server != a.server || old.username != a.username { leaveAccount() }
        currentId = a.id
        UserDefaults.standard.set(currentId, forKey: "current")
        TMDB.use(server: Xtream.normalize(a.server))          // محفوظ الصور لكل مزود لحاله
        api = Xtream(a)
        historyOwner = a.id
        history = (Persist.load("history:\(a.id)") ?? [HistoryItem]()).map { var h = $0; h.url = LinkMask.show(h.url, accounts, fallback: a); return h }
        favs = Set(Persist.load("favs:\(a.id)") ?? [String]())
        liveCats = []; channels = []; movieCats = []; movies = []; seriesCats = []; seriesList = []
    }

    func addAccount(_ a: Account) async throws {
        _ = try await Xtream(a).login()
        accounts.removeAll { $0.id == a.id }
        accounts.append(a)
        saveAccounts()
        open(a)
        firstUpdate()           // أول دخول: صفحة التحديث بالعداد (المباشر ← الأفلام ← المسلسلات)
    }

    /// تعديل حساب موجود: مكانه بالقائمة ما يتغير. السيرفر أو الدخول تغير؟ نتأكد منه، ولو هو الحالي نحدث القوائم
    func updateAccount(_ a: Account) async throws {
        guard let i = accounts.firstIndex(where: { $0.id == a.id }) else { return try await addAccount(a) }
        let old = accounts[i]
        let creds = old.server != a.server || old.username != a.username || old.password != a.password
        if creds { _ = try await Xtream(a).login() }
        accounts[i] = a
        lockedPass.remove(a.id)
        saveAccounts()
        // السيرفر أو الاشتراك تغير: مكتبة القديم ما تنعرض على الجديد لو ما كمل التحديث
        if creds { forgetContent(a.id) }
        if creds && a.id == currentId { open(a); firstUpdate() }
    }

    /// قبل ما نترك الحساب: المشغل يوقف ويحفظ بسجل حسابه، وصفحاته المفتوحة تتقفل
    private func leaveAccount() {
        if PlayerController.shared.req != nil { PlayerController.shared.stop(); flushHistory() }
        DetailsNav.shared.paths = [:]
        DetailsView.forgetAll(); PhoneHomeTV.forgetAll()
    }

    /// مكتبة الحساب المحفوظة (تنعاد من السيرفر). السجل والمفضلة ما تنلمس
    private func forgetContent(_ id: String) {
        try? FileManager.default.removeItem(at: ContentCache.url(id))
        setMissing([], id)
        for k in ["lastUpd:", "acctInfo:"] { UserDefaults.standard.removeObject(forKey: k + id) }
    }

    func removeAccount(_ a: Account) {
        // السجل ينحفظ قبل ما ينشال الحساب من القائمة: بعدها ما نعرف كلمة مروره فتنكتب الروابط بدون إخفائها
        if currentId == a.id { leaveAccount(); flushHistory() }
        accounts.removeAll { $0.id == a.id }
        Secrets.delete(a.id); lockedPass.remove(a.id); forgetContent(a.id)
        if currentId == a.id { if let f = accounts.first { open(f) } else {
            leaveAccount()
            historySave?.cancel(); historySave = nil; historyOwner = ""
            currentId = ""; api = nil; history = []; favs = []
        } }
        saveAccounts()
    }

    /// يحمل القوائم (مرة وحدة) — بالخلفية
    /// طلب واحد لكل حساب: التبديل كان يحمل المكتبة مرتين بنفس الوقت (من الزر ومن الصفحة) = ضعف الطلبات على السيرفر
    func loadAll(force: Bool = false) async {
        guard let id = current?.id else { return }
        if let t = loadTasks[id] { await t.value; return }
        let t = Task { await performLoad(force: force) }
        loadTasks[id] = t
        await t.value
        loadTasks[id] = nil
    }
    @ObservationIgnored private var loadTasks: [String: Task<Void, Never>] = [:]

    private func performLoad(force: Bool) async {
        guard let api, let acc = current, !updating, !updFull, force || channels.isEmpty || movies.isEmpty || !missing(acc.id).isEmpty else { return }
        error = nil
        let file = ContentCache.url(acc.id)

        // ١) اللي محفوظ بالجهاز يطلع على طول (بدون انتظار السيرفر)
        if channels.isEmpty && movies.isEmpty && seriesList.isEmpty,
           let c = await Task.detached(priority: .userInitiated, operation: { () -> ContentCache? in
               // التكرار والشعارات (تعابير نمطية لآلاف القنوات) بالخلفية — كانت على الواجهة وتعلقها أول ما يفتح التطبيق
               ChannelLogos.loadSaved()
               return ContentCache.read(file).map { Self.prepared($0, logos: !ChannelLogos.isDone(acc.id)) }
           }).value, current?.id == acc.id, channels.isEmpty && movies.isEmpty && seriesList.isEmpty {
            apply(c)
            // أول فتحة بعد التحديث: الأسماء والشعارات الجديدة تنحفظ (ما تنحسب مع كل فتحة)
            if !ChannelLogos.isDone(acc.id), channels.contains(where: { $0.src != nil }) { saveContent(acc.id, series: false) }
            Guide.shared.warm(channels)
        }
        guard current?.id == acc.id else { return }
        let hadCache = !(channels.isEmpty && movies.isEmpty)
        loading = !hadCache
        // عندنا نسخة محفوظة وما جا موعد التحديث التلقائي: ما نطلب من السيرفر
        // (وفيه قسم ما وصل آخر مرة؟ نطلبه لحاله)
        let want: Set<Int> = !hadCache || force || autoDue(acc.id) ? [0, 1, 2] : missing(acc.id)
        if want.isEmpty { loading = false; return }

        // ٢) من السيرفر بالخلفية: كل قائمة تطلع أول ما توصل (ما ننتظر الكل)
        var why: [Int: String] = [:]
        await withTaskGroup(of: (Int, ContentPart).self) { g in
            func add(_ i: Int, _ f: @escaping @Sendable () async throws -> ContentPart) {
                guard want.contains(i) else { return }
                g.addTask { do { return (i, try await f()) } catch { return (i, .failed(error)) } }
            }
            add(0) { .liveCats(try await api.liveCategories()) }
            add(0) { .channels(try await Self.fetchLive(api)) }
            add(1) { .movieCats(try await api.vodCategories(series: false)) }
            add(1) { .movies(try await Self.fetchVods(api, series: false)) }
            add(2) { .seriesCats(try await api.vodCategories(series: true)) }
            add(2) { .series(try await Self.fetchVods(api, series: true)) }
            for await (i, part) in g {
                guard current?.id == acc.id else { continue }            // غيرت الحساب بالنص؟ نتجاهل
                // رد فاضي وعندنا قائمة = ما وصل شي: نخلي المحفوظ وما نعتبره تحديث
                let empty = String(localized: "السيرفر أرسل قائمة فاضية"), cats = XError.noCategories.localizedDescription
                switch part {
                case .liveCats(let v): if !v.isEmpty { liveCats = v } else if !liveCats.isEmpty { why[i] = why[i] ?? cats }
                case .channels(let v): if !v.isEmpty { channels = v } else if !channels.isEmpty { why[i] = empty }
                case .movieCats(let v): if !v.isEmpty { movieCats = v } else if !movieCats.isEmpty { why[i] = why[i] ?? cats }
                case .movies(let v): if !v.isEmpty { movies = v } else if !movies.isEmpty { why[i] = empty }
                case .seriesCats(let v): if !v.isEmpty { seriesCats = v } else if !seriesCats.isEmpty { why[i] = why[i] ?? cats }
                case .series(let v): if !v.isEmpty { seriesList = v } else if !seriesList.isEmpty { why[i] = empty }
                case .failed(let e): why[i] = whyFailed(e)
                }
                if loading && (!channels.isEmpty || !movies.isEmpty || !seriesList.isEmpty) { loading = false }
            }
        }
        guard current?.id == acc.id else { return }
        loading = false
        // أقسام ما طلبناها هالمرة وكانت ناقصة تبقى ناقصة
        setMissing(missing(acc.id).subtracting(want).union(why.keys), acc.id)
        if channels.isEmpty && movies.isEmpty && seriesList.isEmpty { error = why.sorted { $0.key < $1.key }.first?.value ?? String(localized: "تعذر تحميل المحتوى. تأكد من الاتصال والاشتراك."); return }
        Guide.shared.warm(channels)
        if why.count < want.count { markUpdated(acc.id); saveContent(acc.id, series: want.contains(2) && why[2] == nil) }
        // سحبت للتحديث وما كمل؟ كان ينتهي كأنه نجح. نفس نافذة التحديث: السبب وإعادة اللي فشل بس
        if force, !why.isEmpty {
            let n = [channels.count, movies.count, seriesList.count]
            gotCount = [:]
            for i in updSteps.indices {
                var u = UpdStep(id: i, title: updSteps[i].title, unit: updSteps[i].unit)
                if let w = why[i] { u.state = 3; u.why = w } else { u.state = 2; u.frac = 1; u.count = n[i] }
                updSteps[i] = u
            }
            updPopup = true
        }
        SearchNorm.warm(channels.map(\.name) + movies.map(\.name) + seriesList.map(\.name))   // أول بحث يكون سريع
    }

    /// شعارات القنوات (iptv-org): الفهرس المحفوظ أول، ولو تحدث من النت نطبقه على القنوات اللي معنا
    func refreshChannelLogos() {
        Task {
            guard await ChannelLogos.prepare(), !channels.isEmpty else { return }      // ما تغير الفهرس = القنوات طبقناه عليها وقت التحميل
            let list = channels
            let acc = currentId
            let out = await Task.detached(priority: .utility) { ChannelLogos.apply(list) }.value
            if currentId == acc, channels.count == list.count, channels.first?.id == list.first?.id, out != list {
                channels = out
                if !isPad { saveContent(acc, series: false) }
            }
        }
    }

    private func apply(_ c: ContentCache) {
        liveCats = c.liveCats; channels = c.channels; movieCats = c.movieCats
        movies = c.movies; seriesCats = c.seriesCats; seriesList = c.seriesList
    }
    /// المحفوظ من نسخ قديمة ممكن فيه تكرار (بالخلفية)
    nonisolated private static func prepared(_ c: ContentCache, logos: Bool) -> ContentCache {
        let ch = c.channels.uniqued()
        return ContentCache(liveCats: c.liveCats.uniqued(), channels: isPad || logos || ch.contains { $0.src == nil } ? ChannelLogos.apply(ch) : ch, movieCats: c.movieCats.uniqued(),
                     movies: c.movies.uniqued(), seriesCats: c.seriesCats.uniqued(), seriesList: c.seriesList.uniqued())
    }

    // MARK: المفضلة
    func isFav(_ key: String) -> Bool { favs.contains(key) }

    /// الأفلام والمسلسلات المفضلة (بحث بالرقم = سريع حتى مع عشرات الآلاف)
    var favoriteVods: [Vod] {
        if favs.isEmpty { return [] }
        let m = Set(favs.compactMap { $0.hasPrefix("movie:") ? String($0.dropFirst(6)) : nil })
        let s = Set(favs.compactMap { $0.hasPrefix("series:") ? String($0.dropFirst(7)) : nil })
        return (m.isEmpty ? [] : movies.filter { m.contains($0.id) }) + (s.isEmpty ? [] : seriesList.filter { s.contains($0.id) })
    }
    func toggleFav(_ key: String) {
        if favs.contains(key) { favs.remove(key) } else { favs.insert(key) }
        if let a = current { Persist.save("favs:\(a.id)", Array(favs)) }
        SyncService.shared.touchFav(key)          // للمزامنة: الأحدث يفوز
        SyncService.shared.kick()
    }

    /// المزامنة: المدموج من الخادم يصير هو اللي عندنا
    func applySync(history h: [HistoryItem], favs f: Set<String>) {
        var byKey: [String: HistoryItem] = [:]
        for it in h + history { if let o = byKey[it.key], o.ts >= it.ts { continue }; byKey[it.key] = it }    // الأحدث يفوز (تقدم صار وقت الطلب يبقى)
        // المحذوف هنا ما يرجع من المزامنة (إلا لو انشاف بعد ما انحذف)
        let tombs = historyTombs
        if !tombs.isEmpty { byKey = byKey.filter { k, v in (tombs[k].map { v.ts.timeIntervalSince1970 > $0 }) ?? true } }
        history = Array(byKey.values.sorted { $0.ts > $1.ts }.prefix(200))
        favs = f
        if let a = current { Persist.save("favs:\(a.id)", Array(favs)) }
        flushHistory()
    }

    // MARK: السجل
    /// حفظ السجل: مؤجل ثانية ويتجمع (بدال ترميز وكتابة 200 عنصر على الواجهة مع كل ضغطة تشغيل وكل 10 ثواني)
    @ObservationIgnored private var historySave: Task<Void, Never>?
    /// صاحب السجل اللي بالذاكرة (مو «الحساب الحالي»: وقت الحذف/التبديل يكون تغير)
    @ObservationIgnored private var historyOwner = ""
    private func saveHistory() {
        historySave?.cancel()
        historySave = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled else { return }
            self.flushHistory()
        }
    }
    /// يحفظ على طول (التطبيق راح للخلفية)
    func flushHistory() {
        historySave?.cancel(); historySave = nil
        if !historyOwner.isEmpty { Persist.save("history:\(historyOwner)", masked(history)) }
    }

    private func masked(_ l: [HistoryItem]) -> [HistoryItem] { l.map { var h = $0; h.url = LinkMask.hide(h.url, accounts); return h } }

    /// السجل: حذف (ضغط مطول). المسلسل ينحذف كامل (السجل يعرضه سطر واحد).
    /// المحذوف ينحفظ بوقته عشان المزامنة ما ترجعه — يرجع بس لو شغلته من جديد بعدها
    func removeHistory(_ h: HistoryItem) {
        let gone = history.filter { $0.key == h.key || (h.type == "episode" && !h.seriesId.isEmpty && $0.type == "episode" && $0.seriesId == h.seriesId) }
        guard !gone.isEmpty else { return }
        var t = historyTombs
        for g in gone { t[g.key] = Date().timeIntervalSince1970 }
        historyTombs = t
        let keys = Set(gone.map(\.key))
        history.removeAll { keys.contains($0.key) }
        saveHistory()
        SyncService.shared.kick()
    }
    /// حذف السجل كامل (ويروح للمزامنة عشان ينحذف من باقي الأجهزة والخادم)
    func clearHistory() {
        guard !history.isEmpty else { return }
        var t = historyTombs
        let now = Date().timeIntervalSince1970
        for g in history { t[g.key] = now }
        historyTombs = t
        history.removeAll()
        flushHistory()
        SyncService.shared.kick(after: 0.3)
    }
    /// المحذوف من السجل: المفتاح ← وقت الحذف (لكل حساب)
    var historyTombs: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: "histDel:\(current?.id ?? "")") as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "histDel:\(current?.id ?? "")") }
    }

    func addHistory(_ r: PlayRequest) {
        guard !r.key.contains("@") else { return }          // ملف محمل من حساب ثاني
        let old = history.first { $0.key == r.key }
        var h = HistoryItem(key: r.key, type: r.type, title: r.title, sub: r.sub, image: r.image,
                            // من ملف محمل: نحفظ رابط السيرفر مو مسار الملف (المسار يتغير مع كل تحديث للتطبيق)
                            url: r.url.isFileURL ? playLink(key: r.key, type: r.type, ext: PlayLink.ext(r.url.pathExtension)) : r.url.absoluteString,
                            seriesId: r.seriesId, season: r.season, epNum: r.epNum)
        if let old { h.pos = old.pos; h.dur = old.dur }     // التشغيل من جديد ما يصفر التقدم
        history.removeAll { $0.key == r.key }
        history.insert(h, at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        saveHistory()
    }

    // MARK: النسخة الاحتياطية لسجل المشاهدة (ملف يتصدر/يتستورد — مثلا من قوقل درايف)

    /// ملف النسخة: سجل المشاهدة للحساب الحالي
    func historyBackupData(withAccount: Bool = false) -> Data? {
        var b = HistoryBackup(created: Date(), account: current?.name ?? "", history: withAccount ? history : masked(history))       // بدون بيانات الحساب = ولا بالروابط
        b.version = 2
        b.favs = Array(favs)
        b.settings = ["autoUpdDays": String(autoUpdateDays)]
        if withAccount { b.server = current?.server; b.username = current?.username; b.password = current?.password }
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? e.encode(b)
    }

    /// يقرا الملف اللي اخترته (لو بـ iCloud وما نزل للجهاز: ينزله أول — قبل كان يفشل والنسخة «ما تنقبل»)
    static func readPicked(_ url: URL) -> Data? {
        if let d = try? Data(contentsOf: url) { return d }
        var out: Data?
        var err: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in out = try? Data(contentsOf: u) }
        return out
    }

    /// يقرا ملف نسخة (يرجع nil لو الملف مو نسخة URROX)
    static func readHistoryBackup(_ d: Data) -> HistoryBackup? {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let b = try? dec.decode(HistoryBackup.self, from: d) { return b }
        if let list = try? dec.decode([HistoryItem].self, from: d) { return HistoryBackup(created: Date(), account: "", history: list) }
        return fromAndroid(d)
    }

    /// نسخة من الأندرويد (الإعدادات كلها بـ prefs) → نسخة الآيفون: السجل والمفضلة وبيانات الحساب
    /// (عشان النسخة تنحفظ من أي جهاز وترجع على أي جهاز)
    static func fromAndroid(_ d: Data) -> HistoryBackup? {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["app"] as? String == "URROX",
              let prefs = o["prefs"] as? [String: Any] else { return nil }
        func str(_ k: String) -> String? { (prefs[k] as? [String: Any])?["v"] as? String }
        func num(_ v: Any?) -> Double { (v as? NSNumber)?.doubleValue ?? Double(v as? String ?? "") ?? 0 }
        var hist: [HistoryItem] = []
        if let s = str("history:{acc}"), let arr = (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [[String: Any]] {
            for h in arr {
                guard let key = h["key"] as? String, !key.isEmpty else { continue }
                var it = HistoryItem(key: key, type: h["type"] as? String ?? "", title: h["title"] as? String ?? "", sub: h["sub"] as? String ?? "",
                                     image: h["image"] as? String ?? "", url: h["url"] as? String ?? "")
                it.seriesId = h["seriesId"] as? String ?? ""
                it.pos = num(h["pos"]); it.dur = num(h["dur"])
                let ts = num(h["ts"]); if ts > 0 { it.ts = Date(timeIntervalSince1970: ts / 1000) }
                it.season = Int(num(h["season"])); it.epNum = Int(num(h["ep"]))
                hist.append(it)
            }
        }
        var favs: [String] = []
        for k in ["live", "movie", "series"] {
            guard let s = str("fav_\(k):{acc}") else { continue }
            let ids = ((try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [Any])?.map { "\($0)" }
                ?? s.split(separator: ",").map(String.init)
            favs += ids.filter { !$0.isEmpty }.map { "\(k):\($0)" }
        }
        let acc = o["account"] as? [String: Any]
        var b = HistoryBackup(created: Date(timeIntervalSince1970: num(o["created"]) / 1000), account: acc?["name"] as? String ?? "", history: hist)
        b.version = 2
        b.favs = favs
        b.server = acc?["server"] as? String
        b.username = acc?["username"] as? String
        b.password = (acc?["password"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return b
    }

    /// يرجع النسخة كاملة: السجل (دمج) + المفضلة + الإعدادات
    @discardableResult
    func applyBackup(_ b: HistoryBackup) -> Int {
        let n = mergeHistory(b.history)
        if let f = b.favs, let a = current {
            for k in f where !favs.contains(k) { SyncService.shared.touchFav(k) }      // للمزامنة: الاسترجاع أحدث من حذف قديم
            favs.formUnion(f)
            Persist.save("favs:\(a.id)", Array(favs))
            SyncService.shared.kick()
        }
        if let d = b.settings?["autoUpdDays"].flatMap(Int.init) { autoUpdateDays = d }
        return n
    }

    /// يدمج النسخة مع السجل الحالي: ما ينحذف شي، ولو نفس العمل موجود ناخذ الأحدث
    @discardableResult
    func mergeHistory(_ items: [HistoryItem]) -> Int {
        var byKey: [String: HistoryItem] = [:]
        for h in history { byKey[h.key] = h }
        var added = 0
        // استرجعت شي كنت حاذفه؟ وقته يصير بعد الحذف (بنفس الترتيب) — كانت المزامنة تحذفه من جديد بعد ثواني
        let tombs = historyTombs
        var bump = 0.0
        let items = items.sorted { $0.ts < $1.ts }.map { h0 -> HistoryItem in
            var h = h0; h.url = LinkMask.show(h.url, accounts, fallback: current)          // نسخة بدون بيانات الحساب: الرابط يرجع بحسابك
            guard let t = tombs[h.key], h.ts.timeIntervalSince1970 <= t else { return h }
            bump += 0.01; h.ts = Date(timeIntervalSince1970: t + 1 + bump); return h
        }
        for h in items {
            if let old = byKey[h.key] { if h.ts > old.ts { byKey[h.key] = h } }
            else { byKey[h.key] = h; added += 1 }
        }
        history = Array(byKey.values.sorted { $0.ts > $1.ts }.prefix(200))
        saveHistory()
        return added
    }

    /// رابط التشغيل من الحساب والعنوان الحالي. فاضي = الصيغة مو معروفة (الحلقة: تنعرف من قائمة الحلقات)
    func playLink(key: String, type: String, ext: String?) -> String {
        guard let api, let id = PlayLink.id(key) else { return "" }
        let u: URL? = switch type {
        case "live": api.liveURL(id)
        case "movie": ext.flatMap { api.vodURL(id, ext: $0) }
        case "episode": ext.flatMap { api.episodeURL(id, ext: $0) }
        default: nil
        }
        return u?.absoluteString ?? ""
    }
    /// تشغيل من السجل: نبني الرابط من جديد (المحفوظ ممكن من عنوان قديم أو ملف محمل انحذف). nil = نفتح صفحة العمل
    func playURL(_ h: HistoryItem) -> URL? {
        let known = PlayLink.ext(h.url) ?? (h.type == "movie" ? movies.first { "movie:\($0.id)" == h.key }.map { PlayLink.ext($0.ext) ?? "mp4" } : nil)
        let s = playLink(key: h.key, type: h.type, ext: known)
        return URL(string: s.isEmpty ? h.url : s).flatMap { $0.scheme == nil ? nil : $0 }
    }

    func saveProgress(_ key: String, pos: Double, dur: Double) {
        guard let i = history.firstIndex(where: { $0.key == key }), dur > 0, pos.isFinite else { return }
        var h = history[i]
        h.pos = pos; h.dur = dur; h.ts = Date()
        if i == 0 { history[0] = h } else { history.remove(at: i); history.insert(h, at: 0) }
        saveHistory()
        SyncService.shared.kickThrottled(after: 8)          // وهو يشتغل: يرفع التقدم كل ~8 ثواني (الأجهزة الثانية تشوفه مباشرة)
    }

    func resumePoint(_ key: String) -> Double {
        guard let h = history.first(where: { $0.key == key }), h.dur > 0, h.pos > 30, h.pos < h.dur - 60 else { return 0 }
        return h.pos
    }

    /// وين وصلت في المسلسل: أبعد حلقة (بالموسم والحلقة) شاهدتها فعلا — تشغيل حلقة قديمة بالغلط ما يغيره
    func seriesFrontier(_ seriesId: String) -> HistoryItem? {
        let eps = history.filter { $0.type == "episode" && $0.seriesId == seriesId }
        if eps.isEmpty { return nil }
        let real = eps.filter { $0.meaningful }
        if real.isEmpty { return eps.max { $0.ts < $1.ts } }
        return real.max { ($0.season, $0.epNum, $0.ts) < ($1.season, $1.epNum, $1.ts) }
    }

    /// السجل للعرض: مسلسل واحد = مدخل واحد
    var displayHistory: [HistoryItem] {
        var out: [HistoryItem] = []; var seen = Set<String>()
        for h in history {
            if h.type != "episode" || h.seriesId.isEmpty { out.append(h); continue }
            if !seen.insert(h.seriesId).inserted { continue }
            out.append(seriesFrontier(h.seriesId) ?? h)
        }
        return out.uniqued()          // نفس المعرف مرتين بالقائمة = ممكن كراش
    }

    var continueWatching: [HistoryItem] {
        displayHistory.filter { $0.type != "live" && $0.dur > 0 && $0.pos > 30 && ($0.type == "episode" || $0.pos < $0.dur - 60) }
    }

    // MARK: تعلم المقدمة والتتر لكل مسلسل (آخر 3 مرات، ناخذ الوسط)
    private func skipList(_ k: String) -> [Double] { UserDefaults.standard.array(forKey: k) as? [Double] ?? [] }
    private func pushSkip(_ k: String, _ v: Double) { UserDefaults.standard.set(Array((skipList(k) + [v]).suffix(3)), forKey: k) }
    private func median(_ l: [Double]) -> Double? { l.isEmpty ? nil : l.sorted()[l.count / 2] }

    func learnIntro(_ series: String, start: Double, end: Double) { pushSkip("introS:\(series)", start); pushSkip("introE:\(series)", end) }
    func intro(_ series: String) -> (Double, Double)? {
        guard let s = median(skipList("introS:\(series)")), let e = median(skipList("introE:\(series)")), e > s else { return nil }
        return (s, e)
    }
    func learnCredits(_ series: String, left: Double) { pushSkip("credits:\(series)", left) }
    func credits(_ series: String) -> Double? { median(skipList("credits:\(series)")) }

    // MARK: التحية
    var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        let hello = (4...11).contains(h) ? String(localized: "صباح الخير") : String(localized: "مساء الخير")
        let who = current?.name.trimmingCharacters(in: .whitespaces) ?? ""
        return who.isEmpty ? hello : String(localized: "\(hello)، \(who)")
    }
}

/// حفظ بسيط (JSON في UserDefaults)
enum Persist {
    static func save<T: Encodable>(_ k: String, _ v: T) {
        if let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: k) }
    }
    static func load<T: Decodable>(_ k: String) -> T? {
        guard let d = UserDefaults.standard.data(forKey: k) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
}

/// حلقات المسلسل الحالي بالترتيب (للسابقة/التالية)
struct SeriesQueue {
    var seriesId: String
    var name: String
    var image: String
    var list: [Episode]

    func index(of key: String) -> Int? { list.firstIndex { "ep:\($0.id)" == key } }

    @MainActor
    func request(_ i: Int) -> PlayRequest? {
        guard list.indices.contains(i), let api = AppModel.shared.api else { return nil }
        let e = list[i]
        guard let u = api.episodeURL(e.id, ext: e.ext) else { return nil }
        let key = "ep:\(e.id)"
        return PlayRequest(url: u, key: key, title: name, sub: String(localized: "الموسم \(e.season) · الحلقة \(e.num)"), type: "episode",
                           image: e.image.isEmpty ? image : e.image, seriesId: seriesId, season: e.season, epNum: e.num,
                           start: AppModel.shared.resumePoint(key))
    }
}


/// نسخة من القوائم محفوظة بالجهاز: الرئيسية تفتح على طول، والتحديث من السيرفر بالخلفية
struct ContentCache: Codable, Sendable {
    var liveCats: [Category]
    var channels: [Channel]
    var movieCats: [Category]
    var movies: [Vod]
    var seriesCats: [Category]
    var seriesList: [Vod]

    static func url(_ accountId: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let safe = accountId.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "acc"
        return dir.appendingPathComponent("content-\(safe).json")
    }
    static func read(_ u: URL) -> ContentCache? {
        guard let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(ContentCache.self, from: d)
    }
    static func write(_ c: ContentCache, _ u: URL) {
        if let d = try? JSONEncoder().encode(c) { try? d.write(to: u, options: .atomic) }
    }
}

enum ContentPart: Sendable {
    case liveCats([Category]), channels([Channel]), movieCats([Category]), movies([Vod]), seriesCats([Category]), series([Vod]), failed(Error)
}

/// مرة وحدة بعد التحديث: ننظف نسخ بيانات الدخول القديمة من الجهاز (روابط السجل والتحميلات تنكتب من جديد بدونها)
enum CredentialCleanup {
    private static let flag = "credCleanup"
    static func run() {
        // ملف نسخة بقى بالمجلد المؤقت (انقفل التطبيق وصفحة النسخة مفتوحة): ممكن فيه كلمة المرور، يتنظف كل فتحة
        for u in (try? FileManager.default.contentsOfDirectory(at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        where u.lastPathComponent.hasPrefix("URROX-backup-") { try? FileManager.default.removeItem(at: u) }
        guard UserDefaults.standard.integer(forKey: flag) < 1 else { return }
        UserDefaults.standard.set(1, forKey: flag)
        // كاش الشبكة المشترك كان يحفظ روابط السيرفر (فيها الاسم وكلمة المرور)
        URLCache.shared.removeAllCachedResponses()
        if let e = UserDefaults.standard.string(forKey: MPVEngine.crashKey) { UserDefaults.standard.set(LinkMask.scrub(e), forKey: MPVEngine.crashKey) }
        let d = UserDefaults.standard, all: [Account] = AccountStore.load().accounts
        for k in d.dictionaryRepresentation().keys where k.hasPrefix("history:") {
            guard let l: [HistoryItem] = Persist.load(k) else { continue }
            Persist.save(k, l.map { var h = $0; h.url = LinkMask.hide(h.url, all); return h })
        }
    }
}
