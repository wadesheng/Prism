import AppKit
import UniformTypeIdentifiers

@MainActor
enum ExportSavePanel {
    static func destination(
        defaultFilename: String,
        contentType: UTType
    ) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultFilename
        panel.allowedContentTypes = [contentType]
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}
