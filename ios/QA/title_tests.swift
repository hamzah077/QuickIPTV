// يشتغل بدون محاكي ولا بناء التطبيق:  swiftc ios/URROX/TitleMatch.swift ios/QA/title_tests.swift -o /tmp/t && /tmp/t
import Foundation

@main struct T {
    static var bad = 0, n = 0
    static func eq<X: Equatable>(_ a: X, _ b: X, _ w: String) { n += 1; if a != b { bad += 1; print("FAIL \(w): \(a) ≠ \(b)") } }
    static func ok(_ c: Bool, _ w: String) { n += 1; if !c { bad += 1; print("FAIL \(w)") } }
    /// (اسم السيرفر، لازم يكون بين أسماء البحث، السنة)
    static func names(_ raw: String, _ want: [String], _ year: Int?, _ show: String? = nil) {
        let p = TitleMatch.parse(raw, thisYear: 2026), c = p.candidates.map(\.text)
        for w in want { ok(c.contains(w), "«\(raw)» ناقص «\(w)» \(c)") }
        eq(p.year, year, "سنة «\(raw)»"); if let show { eq(p.name, show, "عرض «\(raw)»") }
        ok(c.count <= 8, "«\(raw)» أسماء كثيرة \(c)")
    }
    /// نتيجة TMDB: (رقم، أسماء، سنة)
    static func pick(_ raw: String, _ rs: [(Int, [String], Int)], series: Bool = false) -> Int? {
        var best: (Int, Double)?
        for c in TitleMatch.parse(raw, thisYear: 2026).candidates { for r in rs { let s = TitleMatch.score(c, titles: r.1, year: r.2, series: series); if s >= TitleMatch.accept, s > (best?.1 ?? 0) { best = (r.0, s) } } }
        return best?.0
    }

    static func main() {
        let ar = "أحلى نصيب", al = "احلى نصيب"
        names(ar, [ar], nil, ar); names(al, [al], nil, al); names("\(al) (2026)", [al], 2026, al)
        names("AR | \(al) HD", [al], nil, al); names("مسلسل \(al) 2026", [al], 2026, al)
        names("Ahla Naseeb", ["Ahla Naseeb"], nil); names("Ahla Naseeb - \(ar)", ["Ahla Naseeb", ar], nil); names("\(ar) | Ahla Naseeb", ["Ahla Naseeb", ar], nil)
        names("Ahla Naseeb (\(ar))", ["Ahla Naseeb", ar], nil); names("[Arabic] \(ar) S01", [ar], nil, ar); names("AR: \(al) 1080p WEB-DL", [al], nil, al)
        names("Breaking Bad - بريكنج باد", ["Breaking Bad", "بريكنج باد"], nil, "Breaking Bad"); names("بريكنج باد | Breaking Bad", ["Breaking Bad", "بريكنج باد"], nil)
        names("بريكنج باد Breaking Bad", ["Breaking Bad", "بريكنج باد"], nil); names("Breaking Bad بريكنج باد 2008", ["Breaking Bad", "بريكنج باد"], 2008)
        names("The Last of Us (2023) مترجم", ["The Last of Us"], 2023, "The Last of Us"); names("4K | فيلم عربي - English Title", ["English Title"], nil)
        names("أحلى نصيب الموسم الأول الحلقة 5", [ar], nil, ar); names("احلى نصيب الموسم 2", [al], nil, al); names("أحلى نصيب ٢٠٢٦", [ar], 2026, ar)
        // أرقام من الاسم
        names("1917", ["1917"], nil, "1917"); names("2012", ["2012"], nil, "2012"); names("2012 (2009)", ["2012"], 2009, "2012"); names("1917 2019", ["1917"], 2019)
        names("AR | 1917 HD", ["1917"], nil); names("Wonder Woman 1984", ["Wonder Woman 1984", "Wonder Woman"], 1984); names("Blade Runner 2049 (2017)", ["Blade Runner 2049"], 2017)
        names("Blade Runner 2049", ["Blade Runner 2049"], nil); names("Toy Story 3", ["Toy Story 3"], nil); names("Se7en", ["Se7en"], nil); names("300", ["300"], nil); names("الفيل الأزرق 2", ["الفيل الأزرق 2"], nil)
        names("24 Season 1", ["24"], nil); names("The 100 S03", ["The 100"], nil)
        // كلمات تشبه الوسوم
        names("IT: Chapter Two (2019)", ["Chapter Two"], 2019); names("كامل العدد", ["كامل العدد"], nil, "كامل العدد"); names("VIP", ["VIP"], nil, "VIP"); names("فيلم ثقافي", ["ثقافي", "فيلم ثقافي"], nil)
        names("The.Runner.2026.1080p.WEB-DL.x264", ["The Runner"], 2026, "The Runner"); names("NETFLIX: Squid Game S01E01", ["Squid Game"], nil, "Squid Game"); names("Spider-Man: No Way Home", ["Spider-Man: No Way Home"], nil)
        names("Shahid VIP - العتاولة (2024) مدبلج", ["العتاولة"], 2024, "العتاولة"); names("|AR| باب الحارة ج 12", ["باب الحارة ج 12"], nil)
        names("العربية AR 4K", ["العربية"], nil, "العربية"); names("Hd", ["Hd"], nil)
        // المطابقة
        let a = (1, ["Ahla Naseeb", ar], 2026), w84 = (2, ["Wonder Woman 1984"], 2020), ww = (3, ["Wonder Woman"], 2017), us = (4, ["The Last of Us"], 2023), un = (9, ["Something Else"], 2026)
        for r in [ar, al, "\(al) (2026)", "AR | \(al) HD", "مسلسل \(al) 2026", "Ahla Naseeb", "Ahla Naseeb - \(ar)", "\(ar) | Ahla Naseeb", "Ahla Naseeb (\(ar))", "[Arabic] \(ar) S01", "AR: \(al) 1080p WEB-DL"] { eq(pick(r, [un, a], series: true), 1, "مطابقة «\(r)»") }
        eq(pick("Wonder Woman 1984", [ww, w84]), 2, "الرقم من الاسم"); eq(pick("Last of Us 2023", [un, us], series: true), 4, "بدون the")
        eq(pick("Unknown Thing 2026", [un, a]), nil, "نفس السنة ما تكفي"); eq(pick("Toy Story 3 (2010)", [(5, ["Toy Story"], 1995), (6, ["Toy Story 2"], 1999), (7, ["Toy Story 3"], 2010)]), 7, "أجزاء")
        eq(pick("Toy Story 3 (2010)", [(6, ["Toy Story 2"], 2010)]), nil, "رقم جزء مختلف"); eq(pick("Dune (2021)", [(1, ["Dune"], 1984)]), nil, "سنة بعيدة"); eq(pick("Dune (2021)", [(1, ["Dune"], 1984), (2, ["Dune"], 2021)]), 2, "نفس الاسم سنتين")
        eq(pick("Dune (2021)", [(2, ["Dune"], 2022)]), 2, "فرق سنة"); eq(pick("Grey's Anatomy (2024)", [(3, ["Grey's Anatomy"], 2005)], series: true), 3, "سنة موسم متأخر"); eq(pick("Greys Anatomy", [(3, ["Grey's Anatomy"], 2005)], series: true), 3, "فاصلة علوية")
        eq(pick("Star Wars: Andor", [(3, ["Andor"], 2022)], series: true), nil, "جزء بدون سنة"); eq(pick("Star Wars: Andor (2022)", [(3, ["Andor"], 2022)], series: true), 3, "جزء بسنة تطابق")
        eq(TitleMatch.similarity("أُحلى نصيب", "احلي نصيب"), 1, "تشكيل"); eq(TitleMatch.fold("العتاولة"), TitleMatch.fold("العتاوله"), "تاء"); eq(TitleMatch.fold("Amélie"), "amelie", "لهجات")
        ok(TitleMatch.spellings(al).contains(ar), "الهمزة \(TitleMatch.spellings(al))"); eq(TitleMatch.spellings("Dune"), ["Dune"], "لاتيني")
        // الحذر (الآيفون): مو أكيد = صورة السيرفر
        func sure(_ raw: String, _ rs: [(Int, [String], Int, Int)], series: Bool = false) -> Int? {
            let c = TitleMatch.parse(raw, thisYear: 2026).candidates[0]
            return TitleMatch.clear(rs.compactMap { r in let s = TitleMatch.strictScore(c, titles: r.1, year: r.2, series: series); return s >= TitleMatch.accept ? .init(id: r.0, score: s, votes: r.3) : nil }, c)?.id
        }
        func trust(_ raw: String, _ ts: [String], _ y: Int, _ o: String) -> Bool { let p = TitleMatch.parse(raw, thisYear: 2026); return TitleMatch.trusts(p, nameYear: p.year, titles: ts, year: y, original: o, series: false) }
        ok(!trust("The Runner (2024)", ["Lake House"], 2024, "en"), "نفس السنة واسم ثاني"); ok(trust("Dune (2021)", ["Dune"], 2021, "en"), "رقم صحيح")
        ok(trust("البداية (2010)", ["Inception", "استهلال"], 2010, "en"), "ترجمة مختلفة"); ok(!trust("العتاولة (2024)", ["نعمة الأفوكاتو"], 2024, "ar"), "عمل عربي ثاني")
        eq(sure("Inception", [(1, ["Inception"], 2010, 36000), (2, ["Inception"], 2014, 3)]), 1, "مشهور بدون سنة"); eq(sure("The Runner", [(1, ["The Runner"], 2015, 300), (2, ["The Runner"], 2021, 90)]), nil, "اسم مشترك")
        eq(sure("Avatar (2024)", [(1, ["Avatar: Behind"], 2024, 500)]), nil, "نفس البداية"); eq(sure(ar, [(1, [al], 2026, 0)]), 1, "عربي جديد"); eq(sure("الهروب", [(1, ["الهروب"], 1991, 12)]), nil, "كلمة وحدة")
        // الشعار
        eq(TitleMatch.logoOrder(original: "ar", app: .en).first, "ar", "عربي بواجهة إنجليزية"); eq(TitleMatch.logoOrder(original: "en", app: .ar).first, "en", "إنجليزي بواجهة عربية"); eq(TitleMatch.logoOrder(original: "tr", app: .ar).first, "ar", "تركي"); eq(Set(TitleMatch.logoOrder(original: "ko", app: .en)).count, 3, "كل اللغات احتياط")
        eq(TitleMatch.episodeNumber("Show S02E07"), 7, "S02E07"); eq(TitleMatch.episodeNumber("الحلقة ١٢"), 12, "حلقة"); eq(TitleMatch.episodeNumber("Pilot"), nil, "بدون رقم")
        print("\(n - bad)/\(n)"); exit(bad == 0 ? 0 : 1)
    }
}
