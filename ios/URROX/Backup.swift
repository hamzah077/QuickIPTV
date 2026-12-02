import SwiftUI
import UniformTypeIdentifiers

// MARK: - الإعدادات ← النسخة الاحتياطية (سجل المشاهدة)
// تصدير: ملف بقائمة المشاركة ← تختار Drive (أو الملفات، أو أي مكان)
// استيراد: تختار الملف من Drive عن طريق تطبيق الملفات ← يندمج مع سجلك (ما ينحذف شي)

struct BackupView: View {
    @Environment(AppModel.self) private var model
    @State private var exportURL: URL?
    @State private var importing = false
    @State private var pending: HistoryBackup?
    @State private var message: String?
    /// النسخة تشمل كلمة المرور (تقدر ترجّع الحساب كامل من شاشة الدخول)
    @AppStorage("backupWithAcc") private var withAccount = true

    var body: some View {
        List {
            SwiftUI.Section {
                LabeledContent("سجل المشاهدة", value: String(localized: "\(model.history.count) عنصر"))
                LabeledContent("المفضلة", value: String(localized: "\(model.favs.count) عنصر"))
                Toggle("مع بيانات الحساب", isOn: $withAccount)
            } footer: {
                Text("اسم المستخدم وكلمة المرور والخادم — يمكنك استعادة الحساب كاملاً من شاشة الدخول. لا ترسل الملف لأحد.")
            }
            SwiftUI.Section {
                if let u = exportURL {
                    ShareLink(item: u) {
                        Label("تصدير ملف النسخة…", systemImage: "square.and.arrow.up")
                    }
                } else {
                    Label("تصدير ملف النسخة…", systemImage: "square.and.arrow.up").foregroundStyle(Theme.muted)
                }
                Button { importing = true } label: {
                    Label("استيراد من ملف…", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("يفتح التصدير قائمة المشاركة: اختر Drive لحفظ النسخة في Google Drive. وعند الاستيراد اختر الملف من Drive داخل تطبيق الملفات، وسيُدمج مع سجلك الحالي دون حذف أي شيء.")
            }
        }
        .navigationTitle("النسخة الاحتياطية")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(model.history.count)-\(model.favs.count)-\(withAccount)") { makeFile() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data]) { result in
            guard case .success(let url) = result else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            guard let d = try? Data(contentsOf: url), let b = AppModel.readHistoryBackup(d) else {
                message = String(localized: "هذا الملف ليس نسخة سجل مشاهدة من URROX")
                return
            }
            pending = b
        }
        .modifier(RestoreAlert(pending: $pending) { b in
            let n = model.applyBackup(b)
            message = n > 0 ? String(localized: "أُضيف \(n) عنصر إلى سجلك") : String(localized: "سجلك يحتوي على كل ما في النسخة")
        })
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("تم", role: .cancel) { message = nil }
        }
    }

    /// يجهّز ملف النسخة (اسمه فيه التاريخ) عشان زر المشاركة يكون جاهز
    private func makeFile() {
        guard let d = model.historyBackupData(withAccount: withAccount) else { exportURL = nil; return }
        let day = Date().formatted(.iso8601.year().month().day())
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("URROX-backup-\(day).json")
        do { try d.write(to: u, options: .atomic); exportURL = u } catch { exportURL = nil }
    }
}

/// تنبيه الاسترجاع: iOS 27 يستخدم alert(item:) الجديد، والأقدم نفس الطريقة السابقة
private struct RestoreAlert: ViewModifier {
    @Binding var pending: HistoryBackup?
    let restore: (HistoryBackup) -> Void

    private func info(_ b: HistoryBackup) -> Text {
        Text("نسخة \(b.created.formatted(date: .abbreviated, time: .shortened)) · \(b.history.count) عنصر\nتُدمج مع سجلك الحالي (لن يُحذف شيء)")
    }

    func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            content.alert("استرجاع سجل المشاهدة؟", item: $pending) { b in
                Button("استرجاع") { restore(b) }
                Button("إلغاء", role: .cancel) {}
            } message: { b in
                info(b)
            }
        } else {
            legacy(content)
        }
        #else
        legacy(content)
        #endif
    }

    private func legacy(_ content: Content) -> some View {
        content.alert("استرجاع سجل المشاهدة؟", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("استرجاع") {
                if let b = pending { restore(b) }
                pending = nil
            }
            Button("إلغاء", role: .cancel) { pending = nil }
        } message: {
            if let b = pending { info(b) }
        }
    }
}
