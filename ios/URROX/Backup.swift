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
    /// النسخة تشمل بيانات الدخول: مطفي كل مرة تفتح الصفحة (الملف نص مقروء، واللي يوصله يقدر يستخدم اشتراكك)
    @State private var withAccount = false

    var body: some View {
        List {
            SwiftUI.Section {
                LabeledContent("سجل المشاهدة", value: String(localized: "\(model.history.count) عنصر"))
                LabeledContent("المفضلة", value: String(localized: "\(model.favs.count) عنصر"))
                Toggle("مع بيانات الحساب", isOn: $withAccount).tint(.green)
            } footer: {
                if withAccount { Text("الملف سيحتوي على اسم المستخدم وكلمة المرور كنص مقروء. لا ترسله لأحد.") }
            }
            SwiftUI.Section {
                if let u = exportURL {
                    ShareLink(item: u) {
                        Label("تصدير ملف النسخة…", systemImage: "square.and.arrow.up")
                    }
                } else {
                    Label("تصدير ملف النسخة…", systemImage: "square.and.arrow.up").foregroundStyle(Theme.muted)
                }
                Button { FilePicker.pick { url in if let url { importFile(url) } } } label: {
                    Label("استيراد من ملف…", systemImage: "square.and.arrow.down")
                }
            }
        }
        .navigationTitle("النسخة الاحتياطية")
        // ممكن فيه كلمة المرور: ما يبقى بالجهاز بعد ما تطلع من الصفحة
        .onDisappear { if let u = exportURL { try? FileManager.default.removeItem(at: u); exportURL = nil } }
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(model.history.count)-\(model.favs.count)-\(withAccount)") { makeFile() }
        .modifier(RestoreAlert(pending: $pending) { b in
            let n = model.applyBackup(b)
            message = n > 0 ? String(localized: "أضيف \(n) عنصر إلى سجلك") : String(localized: "سجلك يحتوي على كل ما في النسخة")
        })
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("تم", role: .cancel) { message = nil }
        }
    }

    /// يجهز ملف النسخة (اسمه فيه التاريخ) عشان زر المشاركة يكون جاهز
    private func importFile(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        guard let d = AppModel.readPicked(url), let b = AppModel.readHistoryBackup(d) else {
            message = String(localized: "هذا الملف ليس نسخة سجل مشاهدة من URROX")
            return
        }
        pending = b
    }

    private func makeFile() {
        guard let d = model.historyBackupData(withAccount: withAccount) else { exportURL = nil; return }
        let day = Date().formatted(.iso8601.year().month().day())
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("URROX-backup-\(day).json")
        do { try d.write(to: u, options: [.atomic, .completeFileProtection]); exportURL = u } catch { exportURL = nil }
    }
}

/// تنبيه الاسترجاع: iOS 27 يستخدم alert(item:) الجديد، والأقدم نفس الطريقة السابقة
private struct RestoreAlert: ViewModifier {
    @Binding var pending: HistoryBackup?
    let restore: (HistoryBackup) -> Void

    private func info(_ b: HistoryBackup) -> Text {
        Text("نسخة \(b.created.formatted(date: .abbreviated, time: .shortened)) · \(b.history.count) عنصر\nتدمج مع سجلك الحالي (لن يحذف شيء)")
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

/// اختيار ملف بصفحة الملفات حق النظام — مباشرة من UIKit (مو fileImporter):
/// fileImporter بالآيفون أحيانا يفتح الصفحة والضغط على الملف ما يسوي شي (الصفحة ما ترجع النتيجة لو انعادت الشاشة اللي فتحتها).
/// هنا الصفحة تنعرض من أعلى شاشة بالتطبيق، وتنسخ الملف للتطبيق (asCopy) — يشتغل من iCloud ومن الجهاز.
@MainActor final class FilePicker: NSObject, UIDocumentPickerDelegate {
    private static var current: FilePicker?
    private var done: ((URL?) -> Void)?

    static func pick(_ types: [UTType] = [.json, .item], _ done: @escaping (URL?) -> Void) {
        let p = FilePicker()
        p.done = done
        current = p
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        vc.delegate = p
        vc.allowsMultipleSelection = false
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let next = top?.presentedViewController { top = next }
        guard let top else { done(nil); current = nil; return }
        top.present(vc, animated: true)
    }

    func documentPicker(_ c: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finish(urls.first) }
    func documentPickerWasCancelled(_ c: UIDocumentPickerViewController) { finish(nil) }
    private func finish(_ u: URL?) { done?(u); done = nil; Self.current = nil }
}
