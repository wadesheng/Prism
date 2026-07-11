import Foundation
import Testing

@Suite("Apple Silicon release architecture")
struct DistributionArchitectureTests {
    @Test("Packaging and verification require arm64 only")
    func arm64Only() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let package = try String(
            contentsOf: root.appending(path: "script/package_release.sh"),
            encoding: .utf8
        )
        let verify = try String(
            contentsOf: root.appending(path: "script/verify_release_bundle.sh"),
            encoding: .utf8
        )

        #expect(package.contains("SWIFT_BUILD_ARGUMENTS=(-c release --arch arm64)"))
        #expect(!package.contains("--arch x86_64"))
        #expect(verify.contains("ARCHITECTURES\" == \"arm64"))
        #expect(!verify.contains("required_architecture in arm64 x86_64"))
    }
}
