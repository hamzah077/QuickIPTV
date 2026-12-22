import SwiftUI

// MARK: - تحديث القوائم بعداد: المباشر ← الأفلام ← المسلسلات (نفس الأندرويد)

/// صفوف الخطوات الثلاث
struct UpdateRows: View {
    @Environment(AppModel.self) private var model
    var big = false

    var body: some View {
        VStack(spacing: 8) {
            ForEach(model.updSteps) { s in
                HStack(spacing: 10) {
                    icon(s).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(s.title).font((big ? Font.body : .subheadline).weight(.semibold))
                            Spacer()
                            Text(label(s)).font(.footnote.monospacedDigit()).foregroundStyle(Theme.muted)
                        }
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.1))
                                Capsule().fill(Theme.red).frame(width: g.size.width * (s.state == 2 ? 1 : s.state == 3 ? 0 : s.frac))
                            }
                        }
                        .frame(height: 4)
                        .environment(\.layoutDirection, AppLang.direction)
                        if s.state == 3, !s.why.isEmpty { Text(s.why).font(.caption).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                .accessibilityElement(children: .combine)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .animation(.calm(.linear(duration: 0.2)), value: s.frac)
            }
        }
    }

    private func icon(_ s: AppModel.UpdStep) -> some View {
        let (t, fg, bg): (String, Color, Color) = switch s.state {
        case 2: ("checkmark", Color.green, Color.green.opacity(0.18))
        case 1: ("arrow.triangle.2.circlepath", Color.primary, Color.primary.opacity(0.12))
        case 3: ("exclamationmark", Theme.red, Theme.red.opacity(0.2))
        default: ("circle.fill", Theme.muted, Color.primary.opacity(0.05))
        }
        return Image(systemName: t).font(.system(size: s.state == 0 ? 5 : 12, weight: .bold)).foregroundStyle(fg)
            .frame(width: 30, height: 30).background(bg, in: Circle())
    }

    private func label(_ s: AppModel.UpdStep) -> String {
        switch s.state {
        case 2: return String(localized: "\(s.count.formatted()) \(s.unit)")
        case 1:
            if s.frac >= 0.9 { return String(localized: "جار الترتيب…") }
            if s.bytes > 0 { return String(format: String(localized: "%.1f م.ب"), Double(s.bytes) / 1_048_576) }
            return s.frac > 0 ? String(localized: "\(Int(s.frac / 0.9 * 100))٪") : String(localized: "جار الاتصال…")
        case 3: return String(localized: "تعذر — سيستخدم الموجود")
        default: return String(localized: "في الانتظار")
        }
    }
}

/// أول دخول: صفحة كاملة، ولما تخلص تدخل التطبيق لحالها
struct UpdateFullView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Text("\(model.updTotal)٪").font(.system(size: 48, weight: .bold).monospacedDigit())
                .contentTransition(.numericText()).animation(.calm(.default), value: model.updTotal)
                .padding(.top, 70)
            Text(model.updating ? String(localized: "جار تجهيز قوائمك…") : model.updFailed ? String(localized: "التحديث ما كمل") : String(localized: "جاهز")).foregroundStyle(Theme.muted).padding(.top, 4).padding(.bottom, 28)
            UpdateRows(big: true)
            if model.updFailed { RetryUpdate().padding(.top, 14) }
            Spacer()
            // السيرفر بطيء؟ تقدر تدخل والتحديث يكمل بالخلفية
            Button { model.updFull = false } label: {
                Text(model.updFailed ? String(localized: "ادخل التطبيق") : String(localized: "تخط — أكمل في الخلفية"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(Color.primary.opacity(0.1), in: Capsule())
                    .touch44()               // قبل: النص بس ينضغط (٢٠ نقطة)
            }
            .buttonStyle(.plain)
                .padding(.bottom, 10)
            Text("في المرة الأولى فقط — بعدها يفتح مباشرة").font(.footnote).foregroundStyle(Theme.muted).padding(.bottom, 24)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg.ignoresSafeArea())
        .environment(\.layoutDirection, AppLang.direction)
    }
}

/// من الإعدادات: نافذة منبثقة (إخفاء = يكمل بالخلفية)
struct UpdatePopup: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 12) {
                HStack {
                    Text(model.updFailed ? String(localized: "التحديث ما كمل") : String(localized: "تحديث القوائم")).font(.headline)
                    Spacer()
                    Text("\(model.updTotal)٪").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.muted)
                }
                UpdateRows()
                if model.updFailed { RetryUpdate() }
                Button { model.updPopup = false } label: {
                    Text(model.updating ? String(localized: "إخفاء") : model.updFailed ? String(localized: "إغلاق") : String(localized: "تم")).font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity).frame(height: 42)
                        .background(Color.primary.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .frame(maxWidth: 380)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22, style: .continuous))     // يتبع الفاتح/الليلي
            .padding(.horizontal, 16)
            .environment(\.layoutDirection, AppLang.direction)
        }
        .foregroundStyle(.primary)
    }
}

/// يعيد القوائم اللي فشلت بس
private struct RetryUpdate: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.retryUpdate() } label: {
            Label("إعادة المحاولة", systemImage: "arrow.clockwise").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(Theme.red, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
