import SwiftUI
import UniformTypeIdentifiers

struct AdvisorReportMarkdownDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              data.count <= AdvisorReportExportService.maximumSingleReportBytes else {
            throw CocoaError(.fileReadTooLarge)
        }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct AdvisorReportHTMLDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.html]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              data.count <= AdvisorReportExportService.maximumSingleReportBytes else {
            throw CocoaError(.fileReadTooLarge)
        }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
