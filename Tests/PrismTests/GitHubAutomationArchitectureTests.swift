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

    @Test("Release validates versions and publishes an arm64 internal archive")
    func releaseWorkflow() throws {
        let workflow = try String(
            contentsOf: repositoryRoot().appending(path: ".github/workflows/release.yml"),
            encoding: .utf8
        )

        #expect(releaseWorkflowViolations(in: workflow).isEmpty)

        let excessivePermission = workflow.replacingOccurrences(
            of: "contents: write",
            with: "contents: write\n      id-token: write"
        )
        #expect(!releaseWorkflowViolations(in: excessivePermission).isEmpty)

        let thirdPartyAction = workflow.replacingOccurrences(
            of: "steps:",
            with: "steps:\n      - uses: example/danger@0123456789abcdef"
        )
        #expect(!releaseWorkflowViolations(in: thirdPartyAction).isEmpty)

        let withoutEarlySelection = workflow.replacingOccurrences(
            of: "sudo xcode-select -s \"$SELECTED_XCODE/Contents/Developer\"",
            with: "echo toolchain-selection-delayed"
        )
        let delayedToolchain = withoutEarlySelection.replacingOccurrences(
            of: "swift test -c release",
            with: "swift test -c release\n          sudo xcode-select -s /tmp/too-late",
            options: [],
            range: withoutEarlySelection.range(of: "swift test -c release")
        )
        #expect(!releaseWorkflowViolations(in: delayedToolchain).isEmpty)
    }

    private func releaseWorkflowViolations(in workflow: String) -> [String] {
        let lines = activeYAMLLines(in: workflow)
        let source = lines.map(\.text).joined(separator: "\n")
        var violations: [String] = []
        func require(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() { violations.append(message) }
        }

        require(directScalar(named: "name", atIndent: 0, in: lines) == "Release", "name")
        require(directHeaders(below: ["on"], in: lines) == ["workflow_dispatch"], "trigger")
        let versionInput = directMapping(at: ["on", "workflow_dispatch", "inputs", "version"], in: lines)
        require(versionInput?["required"] == "true" && versionInput?["type"] == "string", "version input")
        let notesInput = directMapping(at: ["on", "workflow_dispatch", "inputs", "release_notes"], in: lines)
        require(notesInput?["required"] == "false" && notesInput?["type"] == "string", "release notes input")
        let prereleaseInput = directMapping(at: ["on", "workflow_dispatch", "inputs", "prerelease"], in: lines)
        require(
            prereleaseInput?["required"] == "true"
                && prereleaseInput?["type"] == "boolean"
                && prereleaseInput?["default"] == "true",
            "prerelease input"
        )
        require(directMapping(at: ["permissions"], in: lines) == ["contents": "read"], "root permissions")
        require(
            directMapping(at: ["jobs", "internal-release", "permissions"], in: lines)
                == ["contents": "write"],
            "release permissions"
        )
        let permissionMappings = lines.indices.compactMap { index in
            lines[index].text == "permissions:" ? directMapping(below: index, in: lines) : nil
        }
        require(
            permissionMappings.filter { $0.values.contains("write") } == [["contents": "write"]],
            "write scope"
        )
        require(directHeaders(below: ["jobs"], in: lines) == ["internal-release"], "single job")
        require(directScalar(named: "runs-on", below: ["jobs", "internal-release"], in: lines) == "macos-15", "runner")
        require(directScalar(named: "timeout-minutes", below: ["jobs", "internal-release"], in: lines) == "45", "timeout")
        require(source.contains("group: release-${{ inputs.version }}"), "concurrency group")
        require(source.contains("cancel-in-progress: false"), "concurrency cancellation")

        let checkout = "actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0"
        let upload = "actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a"
        let actions = actionReferences(in: workflow)
        require(actions == [checkout, upload], "action allowlist")
        require(source.contains("ref: master"), "checkout ref")
        require(source.contains("fetch-depth: 0"), "checkout history")
        require(!source.contains("pull_request_target"), "unsafe trigger")

        let swiftCommands = ["swift test -c release", "./script/package_release.sh --local"]
        let guards = [
            "sudo xcode-select -s",
            "SWIFT_VERSION=\"$(sed",
            "if (( SWIFT_MAJOR < 6 || (SWIFT_MAJOR == 6 && SWIFT_MINOR < 2) ))",
        ]
        for guardText in guards {
            guard let guardRange = source.range(of: guardText) else {
                violations.append("missing toolchain guard: \(guardText)")
                continue
            }
            for command in swiftCommands {
                guard let commandRange = source.range(of: command) else {
                    violations.append("missing build command: \(command)")
                    continue
                }
                require(guardRange.lowerBound < commandRange.lowerBound, "toolchain order")
            }
        }

        let requiredSource = [
            "CFBundleShortVersionString", "CFBundleVersion", "refs/tags/$TAG",
            "[[ ! \"$VERSION\" =~ ^[0-9]+\\.[0-9]+\\.[0-9]+(-[0-9A-Za-z]+(\\.[0-9A-Za-z]+)*)?$ ]]",
            "[[ ! \"$BUILD_NUMBER\" =~ ^[1-9][0-9]*$ ]]", "git ls-remote --exit-code",
            "gh api --include \"/repos/$GITHUB_REPOSITORY/releases/tags/$TAG\"", "HTTP 404",
            "MASTER_SHA=\"$(git rev-parse HEAD)\"", "printf 'version=%s", "printf 'build=%s",
            "printf 'tag=%s", "printf 'master_sha=%s", "printf 'archive=%s",
            "swift test -c release", "./script/package_release.sh --local", "unzip",
            "./script/verify_release_bundle.sh --local", "lipo -archs", "= \"arm64\"",
            "if-no-files-found: error", "retention-days: 30", "arm64-internal",
            "未经过 Developer ID 签名和 Apple notarization", "--notes-file", "--generate-notes",
            "--prerelease", "gh release create \"$TAG\" \"$ARCHIVE\"", "--target \"$MASTER_SHA\"",
            "--title \"Prism $TAG\"", "Prism-$VERSION-$BUILD_NUMBER.zip",
        ]
        for required in requiredSource {
            require(workflow.contains(required), "missing release contract: \(required)")
        }
        require(!source.contains("git push"), "must not push tag")
        require(source.contains("REMOTE_TAG_SHA=\"$(git ls-remote --exit-code origin"), "remote tag verification")
        require(source.contains("gh release view \"$TAG\""), "release verification")
        if let uploadRange = source.range(of: "actions/upload-artifact@"),
           let publishRange = source.range(of: "gh release create \"$TAG\"") {
            require(uploadRange.lowerBound < publishRange.lowerBound, "publish must be last")
        } else {
            violations.append("missing publish order markers")
        }
        return violations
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

    private func actionReferences(in source: String) -> [String] {
        source.split(separator: "\n").compactMap { line in
            var normalized = line.trimmingCharacters(in: .whitespaces)
            if normalized.hasPrefix("- ") { normalized.removeFirst(2) }
            guard normalized.hasPrefix("uses:") else { return nil }
            return String(normalized.dropFirst("uses:".count))
                .trimmingCharacters(in: .whitespaces)
        }
    }

    private func directHeaders(
        below path: [String],
        in lines: [ActiveYAMLLine]
    ) -> [String] {
        guard let bounds = nestedBounds(at: path, in: lines) else { return [] }
        return lines[bounds.range]
            .filter { $0.indent == bounds.indent + 2 && $0.text.contains(":") }
            .map { line in
                String(line.text[..<(line.text.firstIndex(of: ":") ?? line.text.endIndex)])
            }
    }

    private func directScalar(
        named name: String,
        atIndent indent: Int = 0,
        below path: [String] = [],
        in lines: [ActiveYAMLLine]
    ) -> String? {
        let searchRange: Range<Int>
        let expectedIndent: Int
        if path.isEmpty {
            searchRange = 0..<lines.count
            expectedIndent = indent
        } else if let bounds = nestedBounds(at: path, in: lines) {
            searchRange = bounds.range
            expectedIndent = bounds.indent + 2
        } else {
            return nil
        }
        let prefix = "\(name):"
        guard let line = searchRange.map({ lines[$0] }).first(where: {
            $0.indent == expectedIndent && $0.text.hasPrefix(prefix)
        }) else { return nil }
        return String(line.text.dropFirst(prefix.count))
            .trimmingCharacters(in: .whitespaces)
    }

    private func nestedBounds(
        at path: [String],
        in lines: [ActiveYAMLLine]
    ) -> (range: Range<Int>, indent: Int)? {
        var searchRange = 0..<lines.count
        var foundHeader: Int?
        for (depth, component) in path.enumerated() {
            let indent = depth * 2
            guard let header = searchRange.first(where: {
                lines[$0].indent == indent && lines[$0].text == "\(component):"
            }) else { return nil }
            let end = lines[(header + 1)...].firstIndex(where: { $0.indent <= indent })
                ?? lines.count
            searchRange = (header + 1)..<end
            foundHeader = header
        }
        guard let header = foundHeader else { return nil }
        return (searchRange, lines[header].indent)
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
