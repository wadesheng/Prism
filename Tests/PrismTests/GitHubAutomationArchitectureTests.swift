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
        let activeLines = activeYAMLLines(in: workflow)
        let activeSource = activeLines.map(\.text).joined(separator: "\n")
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
                "Select Swift 6.2+ toolchain",
                "/Applications/Xcode_26",
                "xcode-select -s",
                "xcodebuild -version",
                "Swift 6.2 or newer is required",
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

        let selection = try #require(activeSource.range(of: "Select Swift 6.2+ toolchain"))
        let buildCommands = [
            "swift test -c release",
            "swift build -c release --arch arm64",
        ]
        let activations = [
            "xcode-select -s",
            "SWIFT_VERSION=\"$(sed",
            "if (( SWIFT_MAJOR < 6 || (SWIFT_MAJOR == 6 && SWIFT_MINOR < 2) ))",
        ]
        for activation in activations {
            let activationRange = try #require(activeSource.range(of: activation))
            #expect(selection.lowerBound < activationRange.lowerBound)
            for command in buildCommands {
                let commandRange = try #require(activeSource.range(of: command))
                #expect(activationRange.lowerBound < commandRange.lowerBound)
            }
        }

        #expect(
            directMapping(at: ["permissions"], in: activeLines)
                == ["contents": "read"]
        )
        #expect(
            directMapping(
                at: ["jobs", "master-pr-association", "permissions"],
                in: activeLines
            ) == ["contents": "read", "pull-requests": "read"]
        )
        let buildPermissions = directMapping(
            at: ["jobs", "arm64-release", "permissions"],
            in: activeLines
        )
        #expect(buildPermissions == nil || buildPermissions == ["contents": "read"])
        let permissionMappings = activeLines.indices.compactMap { index in
            activeLines[index].text == "permissions:"
                ? directMapping(below: index, in: activeLines)
                : nil
        }
        #expect(permissionMappings.flatMap(\.values).allSatisfy { $0 != "write" })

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

    private struct ActiveYAMLLine {
        let indent: Int
        let text: String
    }

    private func activeYAMLLines(in source: String) -> [ActiveYAMLLine] {
        source.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
            let indent = line.prefix { $0 == " " }.count
            var text = line.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty, !text.hasPrefix("#") else { return nil }
            if let comment = text.range(of: " #") {
                text = String(text[..<comment.lowerBound])
                    .trimmingCharacters(in: .whitespaces)
            }
            guard !text.isEmpty else { return nil }
            return ActiveYAMLLine(indent: indent, text: text)
        }
    }

    private func directMapping(
        at path: [String],
        in lines: [ActiveYAMLLine]
    ) -> [String: String]? {
        var searchRange = 0..<lines.count
        for (depth, component) in path.enumerated() {
            let indent = depth * 2
            guard let header = searchRange.first(where: {
                lines[$0].indent == indent && lines[$0].text == "\(component):"
            }) else {
                return nil
            }
            let end = lines[(header + 1)...].firstIndex(where: { $0.indent <= indent })
                ?? lines.count
            if depth == path.count - 1 {
                return directMapping(below: header, before: end, in: lines)
            }
            searchRange = (header + 1)..<end
        }
        return nil
    }

    private func directMapping(
        below header: Int,
        before explicitEnd: Int? = nil,
        in lines: [ActiveYAMLLine]
    ) -> [String: String] {
        let headerIndent = lines[header].indent
        let end = explicitEnd
            ?? lines[(header + 1)...].firstIndex(where: { $0.indent <= headerIndent })
            ?? lines.count
        var mapping: [String: String] = [:]
        for line in lines[(header + 1)..<end] where line.indent == headerIndent + 2 {
            guard let colon = line.text.firstIndex(of: ":") else { continue }
            let key = String(line.text[..<colon])
            let value = line.text[line.text.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else { continue }
            mapping[key] = value
        }
        return mapping
    }
}
