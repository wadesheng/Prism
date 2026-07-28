import Foundation
import Testing

@Suite("GitHub automation architecture")
struct GitHubAutomationArchitectureTests {
    private static let checkout =
        "actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0"
    private static let releaseSpecificTests = [
        "swift test -c release --filter GitHubAutomationArchitectureTests --no-parallel",
        "swift test -c release --filter DistributionArchitectureTests --no-parallel",
    ]

    @Test("CI is least privilege and audits protected master updates")
    func ciWorkflow() throws {
        let workflow = try text(".github/workflows/ci.yml")

        for required in [
            "name: CI",
            "pull_request:",
            "push:",
            "branches: [master]",
            "workflow_dispatch:",
            "permissions:\n  contents: read",
            "group: ci-${{ github.workflow }}-${{ github.ref }}",
            "cancel-in-progress: ${{ github.event_name == 'pull_request' }}",
            "arm64-release:",
            "runs-on: macos-26",
            "timeout-minutes: 60",
            "swift test -c release --no-parallel",
            "swift build -c release --arch arm64",
            "test \"$ARCHITECTURES\" = \"arm64\"",
            "master-pr-association:",
            "pull-requests: read",
            "commits/$GITHUB_SHA/pulls",
            ".base.ref == \"master\"",
            ".merged_at != null",
            "The master ruleset should block direct pushes",
            "defense-in-depth audit detected a policy bypass",
        ] {
            #expect(workflow.contains(required), "Missing CI contract: \(required)")
        }

        #expect(actionReferences(in: workflow) == [Self.checkout])
        #expect(!workflow.contains("pull_request_target"))
        #expect(!workflow.contains("contents: write"))
        #expect(shellSyntaxFailures(in: workflow).isEmpty)
    }

    @Test("Release verification is read-only and publishes nothing")
    func releaseWorkflow() throws {
        let workflow = try text(".github/workflows/release.yml")

        for required in [
            "name: Release Verification",
            "workflow_dispatch:",
            "version:",
            "required: true",
            "type: string",
            "permissions:\n  contents: read",
            "release-verification:",
            "name: release-verification",
            "runs-on: macos-26",
            "timeout-minutes: 45",
            "actions: read",
            "contents: read",
            "ref: master",
            "fetch-depth: 1",
            "persist-credentials: false",
            "CFBundleShortVersionString",
            "CFBundleVersion",
            "version must be a supported SemVer without v prefix or build metadata",
            "MASTER_SHA=\"$(git rev-parse HEAD)\"",
            "Require successful master CI",
            "/actions/workflows/ci.yml/runs?branch=master&event=push&status=success&head_sha=$MASTER_SHA&per_page=100",
            "-f script/select_successful_master_ci.jq",
            "No valid successful master CI run found for exact SHA",
            "Run release-specific tests",
            "Package ad-hoc arm64 release",
            "./script/package_release.sh --local",
            "Extract and verify archive",
            "./script/verify_release_bundle.sh --local",
            "test \"$ARCHITECTURES\" = \"arm64\"",
            "shasum -a 256",
            "this workflow does not upload artifacts, create tags, or publish GitHub Releases",
        ] + Self.releaseSpecificTests {
            #expect(workflow.contains(required), "Missing Release verification contract: \(required)")
        }

        #expect(actionReferences(in: workflow) == [Self.checkout])
        #expect(!workflow.contains("write"))
        #expect(!workflow.contains("actions/upload-artifact@"))
        #expect(!workflow.contains("gh release"))
        #expect(!workflow.contains("git tag"))
        #expect(!workflow.contains("git push"))
        #expect(!workflow.contains("release_notes"))
        #expect(!workflow.contains("prerelease:"))
        #expect(!workflow.contains("pull_request_target"))
        #expect(shellSyntaxFailures(in: workflow).isEmpty)

        let commands = runBlocks(in: workflow)
            .flatMap { activeCommands(in: $0) }
        #expect(
            commands.filter { $0.hasPrefix("swift test ") } == Self.releaseSpecificTests,
            "Release verification must run exactly the two focused suites"
        )
        #expect(!commands.contains("swift test -c release"))
        #expect(!commands.contains("swift test -c release --no-parallel"))

        try expectOrdered(
            [
                "- name: Validate release metadata",
                "- name: Require successful master CI",
                "- name: Run release-specific tests",
                "- name: Package ad-hoc arm64 release",
                "- name: Extract and verify archive",
            ],
            in: workflow
        )
    }

    @Test("Release CI selector remains fail closed")
    func successfulMasterCISelector() throws {
        let selector = try text("script/select_successful_master_ci.jq")

        for required in [
            ".head_sha == $sha",
            ".head_branch == \"master\"",
            ".event == \"push\"",
            ".status == \"completed\"",
            ".conclusion == \"success\"",
            "\"https://github.com/\" + $repo + \"/actions/runs/\" + (.id | tostring)",
        ] {
            #expect(selector.contains(required), "Missing selector contract: \(required)")
        }
    }

    @Test("Public repository policy is owner-only and proprietary")
    func repositoryGovernance() throws {
        let license = try text("LICENSE")
        let readme = try text("README.md")
        let contributing = try text("CONTRIBUTING.md")
        let security = try text("SECURITY.md")
        let codeowners = try text(".github/CODEOWNERS")
        let issueConfig = try text(".github/ISSUE_TEMPLATE/config.yml")
        let bug = try text(".github/ISSUE_TEMPLATE/bug.yml")
        let support = try text(".github/ISSUE_TEMPLATE/support.yml")

        for required in [
            "Copyright © 2026 wadesheng. All rights reserved.",
            "it is not open-source software",
            "No license is granted to use, copy, modify, merge, publish, distribute",
            "The draft at docs/legal/EULA.md is not an",
            "effective license and does not grant permission",
        ] {
            #expect(license.contains(required), "Missing proprietary license notice: \(required)")
        }

        for required in [
            "源码公开可见，但**不是开源软件**",
            "不接受外部 Pull Request、功能请求或代码贡献",
            "不提供可公开使用的二进制发行版",
            "公开仓库的 `master` ruleset 强制 PR、`arm64-release`、squash-only 与线性历史",
            "不上传 artifact，不创建或移动 tag，也不创建、更新或上传 GitHub Release",
        ] {
            #expect(readme.contains(required), "Missing README governance policy: \(required)")
        }

        for required in [
            "Prism 是由 `@wadesheng` 单独设计、开发和维护的个人项目",
            "本仓库不接受外部 Pull Request、补丁、功能实现、路线图提案",
            "远端默认主分支是 `master`，日常开发不得直接 push `master`",
            "`master` ruleset 强制",
            "必须通过 `arm64-release`",
            "不要求人工审批",
            "只允许 squash merge，并保持线性历史",
            "不上传 artifact、不创建或移动 tag，也不创建、更新或上传 GitHub Release",
        ] {
            #expect(
                contributing.contains(required),
                "Missing maintenance policy: \(required)"
            )
        }

        #expect(security.contains("Report a vulnerability"))
        #expect(security.contains("Do not disclose a suspected vulnerability in a public Issue"))
        #expect(codeowners.trimmingCharacters(in: .whitespacesAndNewlines) == "* @wadesheng")
        #expect(issueConfig.contains("blank_issues_enabled: false"))
        #expect(issueConfig.contains("/security/advisories/new"))
        #expect(bug.contains("labels:\n  - needs-triage"))
        #expect(bug.contains("This is not a security vulnerability or a feature request"))
        #expect(support.contains("It does not accept feature requests, roadmap proposals"))
    }

    @Test("Pull request template is owner-facing and requires evidence")
    func pullRequestTemplate() throws {
        let template = try text(".github/pull_request_template.md")
        for required in [
            "本模板仅供仓库所有者的维护 PR 使用",
            "## 变更范围",
            "## 测试 / 验证证据",
            "## 隐私与数据边界",
            "## 数据迁移与兼容性",
            "## 文档",
        ] {
            #expect(template.contains(required), "Missing PR template prompt: \(required)")
        }
    }

    private func text(_ path: String) throws -> String {
        try String(
            contentsOf: repositoryRoot().appending(path: path),
            encoding: .utf8
        )
    }

    private func repositoryRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func actionReferences(in workflow: String) -> [String] {
        workflow.split(separator: "\n").compactMap { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("uses:") else { return nil }
            return String(trimmed.dropFirst("uses:".count))
                .trimmingCharacters(in: .whitespaces)
        }
    }

    private func runBlocks(in workflow: String) -> [String] {
        let lines = workflow.split(
            separator: "\n",
            omittingEmptySubsequences: false
        ).map(String.init)
        var blocks: [String] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let headerIndent = line.prefix { $0 == " " }.count
            guard line.trimmingCharacters(in: .whitespaces) == "run: |" else {
                index += 1
                continue
            }

            index += 1
            var blockLines: [String] = []
            while index < lines.count {
                let candidate = lines[index]
                let indent = candidate.prefix { $0 == " " }.count
                if !candidate.trimmingCharacters(in: .whitespaces).isEmpty,
                   indent <= headerIndent {
                    break
                }
                let drop = min(candidate.count, headerIndent + 2)
                blockLines.append(String(candidate.dropFirst(drop)))
                index += 1
            }
            blocks.append(blockLines.joined(separator: "\n"))
        }
        return blocks
    }

    private func activeCommands(in block: String) -> [String] {
        block.split(separator: "\n").compactMap { raw in
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { return nil }
            return line
        }
    }

    private func shellSyntaxFailures(in workflow: String) -> [String] {
        runBlocks(in: workflow).enumerated().compactMap { index, block in
            let temporary = FileManager.default.temporaryDirectory
                .appending(path: "prism-workflow-\(UUID().uuidString).sh")
            defer { try? FileManager.default.removeItem(at: temporary) }

            do {
                try block.write(to: temporary, atomically: true, encoding: .utf8)
                let process = Process()
                let output = Pipe()
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
                process.arguments = ["-n", temporary.path]
                process.standardOutput = output
                process.standardError = output
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus != 0 else { return nil }
                let message = String(
                    data: output.fileHandleForReading.readDataToEndOfFile(),
                    encoding: .utf8
                ) ?? "unknown Bash syntax failure"
                return "run block \(index): \(message)"
            } catch {
                return "run block \(index): \(error)"
            }
        }
    }

    private func expectOrdered(_ markers: [String], in source: String) throws {
        var previous: String.Index?
        for marker in markers {
            let range = try #require(source.range(of: marker), "Missing marker: \(marker)")
            if let previous {
                #expect(previous < range.lowerBound, "Out-of-order marker: \(marker)")
            }
            previous = range.lowerBound
        }
    }
}
