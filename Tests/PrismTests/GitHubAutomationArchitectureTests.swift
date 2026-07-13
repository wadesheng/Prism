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
        let checkoutAction = "actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0"

        let contracts: [(area: String, requirements: [String])] = [
            ("triggers and permissions", [
                "name: CI",
                "pull_request:",
                "branches: [master]",
                "push:",
                "workflow_dispatch:",
                "contents: read",
                "pull-requests: read",
            ]),
            ("concurrency", [
                "group: ci-${{ github.workflow }}-${{ github.ref }}",
                "cancel-in-progress: ${{ github.event_name == 'pull_request' }}",
            ]),
            ("arm64 Release job", [
                "arm64-release:",
                "name: arm64-release",
                "runs-on: macos-15",
                "timeout-minutes: 30",
                "# v7.0.0",
                "swift --version",
                "sw_vers",
                "uname -m",
                "swift test -c release",
                "swift build -c release --arch arm64",
                "--show-bin-path",
                "test -x",
                "file \"$EXECUTABLE\"",
                "lipo -archs",
                "= \"arm64\"",
            ]),
            ("master governance job", [
                "master-pr-association:",
                "name: master-pr-association",
                "if: github.event_name == 'push' && github.ref == 'refs/heads/master'",
                "runs-on: ubuntu-latest",
                "timeout-minutes: 5",
                "GH_TOKEN: ${{ github.token }}",
                "commits/$GITHUB_SHA/pulls",
                ".base.ref == \"master\"",
                ".merged_at != null",
                "::error::",
                "Private GitHub Free cannot enforce PR-only",
                "exit 1",
            ]),
        ]
        for contract in contracts {
            for requirement in contract.requirements {
                #expect(
                    workflow.contains(requirement),
                    "Missing \(requirement) from \(contract.area)"
                )
            }
        }

        let actionReferences = workflow.split(separator: "\n").compactMap { line -> String? in
            var normalized = line.trimmingCharacters(in: .whitespaces)
            if normalized.hasPrefix("- ") {
                normalized.removeFirst(2)
            }
            guard normalized.hasPrefix("uses:") else { return nil }
            return String(normalized.dropFirst("uses:".count))
                .trimmingCharacters(in: .whitespaces)
        }
        #expect(actionReferences == [checkoutAction])
        #expect(!workflow.contains("pull_request_target"))
        #expect(!workflow.contains("contents: write"))
        #expect(!workflow.contains("needs:"))
    }

    private func repositoryRoot(filePath: String = #filePath) -> URL {
        URL(fileURLWithPath: filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
