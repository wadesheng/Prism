import Foundation
import Testing

@Suite("GitHub automation architecture")
struct GitHubAutomationArchitectureTests {
    @Test("CI builds arm64 Release artifacts and audits master updates")
    func ciWorkflow() throws {
        let workflow = try String(
            contentsOf: repositoryRoot().appending(path: ".github/workflows/ci.yml"),
            encoding: .utf8
        )

        for requirement in [
            "pull_request:",
            "branches: [master]",
            "push:",
            "workflow_dispatch:",
            "contents: read",
            "pull-requests: read",
            "runs-on: macos-15",
            "swift test -c release",
            "swift build -c release --arch arm64",
            "lipo -archs",
            "refs/heads/master",
            "commits/$GITHUB_SHA/pulls",
            "actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0",
        ] {
            #expect(workflow.contains(requirement), "Missing \(requirement)")
        }
        #expect(!workflow.contains("pull_request_target"))
        #expect(!workflow.contains("contents: write"))
    }

    private func repositoryRoot(filePath: String = #filePath) -> URL {
        URL(fileURLWithPath: filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
