import SwiftUI
import UniformTypeIdentifiers

// MARK: - الإعدادات ← النسخة الاحتياطية (سجل المشاهدة)
// تصدير: ملف بقائمة المشاركة ← تختار Drive (أو الملفات، أو أي مكان)
// استيراد: تختار الملف من Drive عن طريق تطبيق الملفات ← يندمج مع سجلك (ما ينحذف شي)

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
