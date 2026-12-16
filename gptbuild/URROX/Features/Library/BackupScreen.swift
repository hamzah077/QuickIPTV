import SwiftUI
import UniformTypeIdentifiers

private struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data = Data()
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct BackupScreen: View {
    @Environment(LibraryStore.self) private var store
    @State private var document: BackupDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var message = ""
    var body: some View {
        Form {
            Section("Local Backup") {
                Button("Export Backup") {
                    do { document = BackupDocument(data: try store.exportBackup()); exporting = true }
                    catch { message = String(localized: "Could not export backup.") }
                }
                Button("Restore Backup") { importing = true }
                Text("History and favorites only. Credentials are not included.").font(.footnote).foregroundStyle(.secondary)
            }
            if !message.isEmpty { Text(message) }
        }
        .navigationTitle("Backup & Restore")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "URROX-GPT-backup") { result in
            switch result {
            case .success: message = String(localized: "Backup exported.")
            case .failure: message = String(localized: "Could not export backup.")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let granted = url.startAccessingSecurityScopedResource()
                defer { if granted { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                _ = try store.restoreBackup(data)
                message = String(localized: "Backup merged.")
            } catch { message = String(localized: "Could not restore backup.") }
        }
    }
}
