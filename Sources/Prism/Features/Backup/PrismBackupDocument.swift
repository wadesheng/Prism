import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let prismBackup = UTType(
        exportedAs: "com.wadesheng.prism.backup",
        conformingTo: .data
    )
}

struct PrismBackupDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.prismBackup]

    let encryptedData: Data

    init(encryptedData: Data) {
        self.encryptedData = encryptedData
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              data.count <= PrismBackupService.maximumSupportedBytes else {
            throw PrismBackupError.payloadTooLarge
        }
        encryptedData = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: encryptedData)
    }
}
