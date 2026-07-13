import Foundation
import Testing

@Suite("GitHub automation architecture")
struct GitHubAutomationArchitectureTests {
    private static let releaseSpecificTestCommands = [
        "swift test -c release --filter GitHubAutomationArchitectureTests --no-parallel",
        "swift test -c release --filter DistributionArchitectureTests --no-parallel",
    ]

    private static var releaseSpecificTestRunCommands: [String] {
        ["set -euo pipefail"] + releaseSpecificTestCommands
    }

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

    @Test("CI allows one hour for Release tests and arm64 verification")
    func ciTimeoutBudget() throws {
        let workflow = try String(
            contentsOf: repositoryRoot().appending(path: ".github/workflows/ci.yml"),
            encoding: .utf8
        )
        let activeLines = activeYAMLLines(in: workflow)

        #expect(
            directMapping(at: ["jobs", "arm64-release"], in: activeLines)?["timeout-minutes"]
                == "60",
            "arm64-release needs 60 minutes for the Release suite and arm64 build"
        )
    }

    @Test("CI serializes the arm64 Release test step")
    func ciArm64ReleaseTestCommand() throws {
        let workflow = try String(
            contentsOf: repositoryRoot().appending(path: ".github/workflows/ci.yml"),
            encoding: .utf8
        )
        let commands = stepRunCommands(
            named: "Run Release tests",
            below: ["jobs", "arm64-release", "steps"],
            in: activeYAMLLines(in: workflow)
        )

        #expect(
            commands == [[
                "set -euo pipefail",
                "swift test -c release --no-parallel",
            ]],
            "arm64-release must run the Release suite serially"
        )

        let stepsHeader = try #require(workflow.range(of: "    steps:\n"))
        let commandOutsideSteps = workflow.replacingOccurrences(
            of: "    steps:\n",
            with: "    unrelated:\n",
            options: [],
            range: stepsHeader
        )
        #expect(
            stepRunCommands(
                named: "Run Release tests",
                below: ["jobs", "arm64-release", "steps"],
                in: activeYAMLLines(in: commandOutsideSteps)
            ).isEmpty,
            "A same-shaped list outside arm64-release.steps must not satisfy the contract"
        )
    }

    @Test("Release runs only release-specific tests after the master CI gate")
    func releaseTestCommand() throws {
        let root = repositoryRoot()
        let workflow = try String(
            contentsOf: root.appending(path: ".github/workflows/release.yml"),
            encoding: .utf8
        )
        let commands = stepRunCommands(
            named: "Run release-specific tests",
            below: ["jobs", "internal-release", "steps"],
            in: activeYAMLLines(in: workflow)
        )

        #expect(
            commands == [Self.releaseSpecificTestRunCommands],
            "internal-release must run exactly the two serialized release-specific suites"
        )

        let forbiddenUnfilteredCommands = [
            "swift test -c release",
            "swift test -c release --no-parallel",
        ]
        let releaseShellCommands = literalRunBlocks(in: workflow)
            .flatMap { normalizedActiveShellLines(in: $0) }
        #expect(
            forbiddenUnfilteredCommands.allSatisfy { !releaseShellCommands.contains($0) },
            "The Release workflow must not repeat the unfiltered Release suite"
        )

        let renamedStep = workflow.replacingOccurrences(
            of: "      - name: Run release-specific tests\n",
            with: "      - name: Unrelated release-specific tests\n"
        )
        #expect(
            stepRunCommands(
                named: "Run release-specific tests",
                below: ["jobs", "internal-release", "steps"],
                in: activeYAMLLines(in: renamedStep)
            ).isEmpty,
            "The same command in another step must not satisfy the Release contract"
        )

        let stepsHeader = try #require(workflow.range(of: "    steps:\n"))
        let commandOutsideSteps = workflow.replacingOccurrences(
            of: "    steps:\n",
            with: "    unrelated:\n",
            options: [],
            range: stepsHeader
        )
        #expect(
            stepRunCommands(
                named: "Run release-specific tests",
                below: ["jobs", "internal-release", "steps"],
                in: activeYAMLLines(in: commandOutsideSteps)
            ).isEmpty,
            "A same-named step outside jobs.internal-release.steps must not satisfy the contract"
        )

        let ciWorkflow = try String(
            contentsOf: root.appending(path: ".github/workflows/ci.yml"),
            encoding: .utf8
        )
        #expect(
            stepRunCommands(
                named: "Run release-specific tests",
                below: ["jobs", "internal-release", "steps"],
                in: activeYAMLLines(in: ciWorkflow)
            ).isEmpty,
            "The CI workflow must not satisfy the internal-release contract"
        )
    }

    @Test("Release validates versions and publishes an arm64 internal archive")
    func releaseWorkflow() throws {
        let workflow = try String(
            contentsOf: repositoryRoot().appending(path: ".github/workflows/release.yml"),
            encoding: .utf8
        )

        #expect(releaseWorkflowViolations(in: workflow).isEmpty)
        #expect(bashSyntaxFailures(in: workflow).isEmpty)
        #expect(supportedSemverFixtureFailures(in: workflow).isEmpty)
        #expect(successfulMasterCISelectorFixtureFailures().isEmpty)

        let shellMutation = workflow.replacingOccurrences(
            of: "shell: bash",
            with: "shell: sh"
        )
        #expect(
            !releaseWorkflowViolations(in: shellMutation).isEmpty,
            "All workflow run steps must use Bash"
        )

        let persistedCredentials = workflow.replacingOccurrences(
            of: "persist-credentials: false",
            with: "persist-credentials: true"
        )
        #expect(
            !releaseWorkflowViolations(in: persistedCredentials).isEmpty,
            "Checkout credentials must not persist in a contents-write job"
        )
        let missingCredentialPolicy = workflow.replacingOccurrences(
            of: "          persist-credentials: false\n",
            with: ""
        )
        #expect(
            !releaseWorkflowViolations(in: missingCredentialPolicy).isEmpty,
            "Checkout credential policy must be explicit"
        )

        let missingStrictMode = workflow.replacingOccurrences(
            of: "set -euo pipefail",
            with: "echo strict-mode-removed",
            options: [],
            range: workflow.range(of: "set -euo pipefail")
        )
        #expect(
            !releaseWorkflowViolations(in: missingStrictMode).isEmpty,
            "Removing strict mode from one run block must be rejected"
        )

        let excessivePermission = workflow.replacingOccurrences(
            of: "contents: write",
            with: "contents: write\n      id-token: write"
        )
        #expect(
            !releaseWorkflowViolations(in: excessivePermission).isEmpty,
            "Additional write permission must be rejected"
        )
        let missingActionsPermission = workflow.replacingOccurrences(
            of: "      actions: read\n      contents: write\n",
            with: "      contents: write\n"
        )
        #expect(missingActionsPermission != workflow, "Actions permission removal fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: missingActionsPermission).isEmpty,
            "The release job must retain actions: read"
        )

        let thirdPartyAction = workflow.replacingOccurrences(
            of: "steps:",
            with: "steps:\n      - uses: example/danger@0123456789abcdef"
        )
        #expect(
            !releaseWorkflowViolations(in: thirdPartyAction).isEmpty,
            "Third-party dash-uses action must be rejected"
        )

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
        #expect(
            !releaseWorkflowViolations(in: delayedToolchain).isEmpty,
            "Toolchain selection after tests must be rejected"
        )

        let earlySwiftCommands = [
            "swift package describe",
            "/usr/bin/swift package describe",
            "./toolchain/swift package describe",
            "command swift --version",
            "xcrun swift --version",
            "env FOO=bar swift test",
            "nice swift --version",
            "/usr/bin/env FOO=bar swift test",
            "env FOO=bar \\\n          swift test",
            "WRAPPED=\"$(/usr/bin/swift --version)\"",
        ]
        for command in earlySwiftCommands {
            let swiftBeforeSelection = workflow.replacingOccurrences(
                of: "sudo xcode-select -s \"$SELECTED_XCODE/Contents/Developer\"",
                with: "\(command)\n          sudo xcode-select -s \"$SELECTED_XCODE/Contents/Developer\""
            )
            #expect(
                literalRunBlocks(in: swiftBeforeSelection).count == literalRunBlocks(in: workflow).count,
                "Early Swift mutation must not truncate a YAML run block: \(command)"
            )
            #expect(
                stepRunBlock(named: "Select Swift 6.2+ toolchain", in: swiftBeforeSelection)?
                    .contains("sudo xcode-select -s") == true,
                "Early Swift mutation must keep xcode-select in the same YAML run block: \(command)"
            )
            #expect(
                bashSyntaxFailures(in: swiftBeforeSelection).isEmpty,
                "Early Swift mutation must remain valid Bash: \(command)"
            )
            #expect(
                !releaseWorkflowViolations(in: swiftBeforeSelection).isEmpty,
                "Active Swift command before xcode-select must be rejected: \(command)"
            )
        }
        let nonSwiftShellData = [
            "# swift package describe",
            "echo 'swift package describe'",
            "echo \"/usr/bin/swift package describe\"",
            "SWIFT_VERSION=6.2",
            "swiftc --version",
            "test -f ./swift",
        ]
        for command in nonSwiftShellData {
            let harmlessBeforeSelection = workflow.replacingOccurrences(
                of: "sudo xcode-select -s \"$SELECTED_XCODE/Contents/Developer\"",
                with: "\(command)\n          sudo xcode-select -s \"$SELECTED_XCODE/Contents/Developer\""
            )
            #expect(
                releaseWorkflowViolations(in: harmlessBeforeSelection).isEmpty,
                "Non-Swift shell data must not be treated as a Swift command: \(command)"
            )
        }
        let harmlessHistoryData = [
            "echo 'gh release delete \"$TAG\" --yes'",
            "printf '%s\\n' 'git tag -f \"$TAG\" \"$MASTER_SHA\"'",
        ]
        for command in harmlessHistoryData {
            let quotedHistory = workflow.replacingOccurrences(
                of: "          RELEASE_ARGS=(",
                with: "          \(command)\n          RELEASE_ARGS=("
            )
            #expect(
                releaseWorkflowViolations(in: quotedHistory).isEmpty,
                "Quoted diagnostic data must not be treated as history mutation: \(command)"
            )
        }

        let metadataEnvBlock = "          INPUT_VERSION: ${{ inputs.version }}\n          GH_TOKEN: ${{ github.token }}\n        run: |"
        let metadataWithoutToken = workflow.replacingOccurrences(
            of: metadataEnvBlock,
            with: "          INPUT_VERSION: ${{ inputs.version }}\n        run: |"
        )
        #expect(metadataWithoutToken != workflow, "Metadata token removal fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: metadataWithoutToken).isEmpty,
            "Metadata must receive the job token directly"
        )
        let metadataWithWrongToken = workflow.replacingOccurrences(
            of: metadataEnvBlock,
            with: metadataEnvBlock.replacingOccurrences(
                of: "GH_TOKEN: ${{ github.token }}",
                with: "GH_TOKEN: ${{ secrets.RELEASE_TOKEN }}"
            )
        )
        #expect(metadataWithWrongToken != workflow, "Metadata token mismatch fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: metadataWithWrongToken).isEmpty,
            "Metadata must use github.token rather than a separate secret"
        )

        let gateEnvBlock = "          GH_TOKEN: ${{ github.token }}\n          MASTER_SHA: ${{ steps.metadata.outputs.master_sha }}"
        let gateWithoutToken = workflow.replacingOccurrences(
            of: gateEnvBlock,
            with: "          MASTER_SHA: ${{ steps.metadata.outputs.master_sha }}"
        )
        #expect(gateWithoutToken != workflow, "CI gate token removal fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: gateWithoutToken).isEmpty,
            "The CI gate must receive the job token directly"
        )
        let gateWithWrongToken = workflow.replacingOccurrences(
            of: gateEnvBlock,
            with: gateEnvBlock.replacingOccurrences(
                of: "GH_TOKEN: ${{ github.token }}",
                with: "GH_TOKEN: ${{ secrets.RELEASE_TOKEN }}"
            )
        )
        #expect(gateWithWrongToken != workflow, "CI gate token mismatch fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: gateWithWrongToken).isEmpty,
            "The CI gate must use github.token rather than a separate secret"
        )
        let gateWithWrongSHA = workflow.replacingOccurrences(
            of: gateEnvBlock,
            with: gateEnvBlock.replacingOccurrences(
                of: "MASTER_SHA: ${{ steps.metadata.outputs.master_sha }}",
                with: "MASTER_SHA: ${{ github.sha }}"
            )
        )
        #expect(gateWithWrongSHA != workflow, "CI gate SHA mismatch fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: gateWithWrongSHA).isEmpty,
            "The CI gate must check the metadata step's exact master SHA"
        )

        let wrongSelector = workflow.replacingOccurrences(
            of: "-f script/select_successful_master_ci.jq",
            with: "-f script/accept_any_ci.jq"
        )
        #expect(wrongSelector != workflow, "CI selector replacement fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: wrongSelector).isEmpty,
            "The CI gate must call the reviewed selector"
        )
        let selectorWithoutRepo = workflow.replacingOccurrences(
            of: "--arg repo \"$GITHUB_REPOSITORY\"",
            with: "--arg repo \"untrusted/other\""
        )
        #expect(selectorWithoutRepo != workflow, "CI selector repository fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: selectorWithoutRepo).isEmpty,
            "The CI gate must bind run URLs to the active repository"
        )
        let selectorWithoutErrorCapture = workflow.replacingOccurrences(
            of: "\"$CI_RESPONSE\" 2>\"$CI_FILTER_ERRORS\"",
            with: "\"$CI_RESPONSE\""
        )
        #expect(selectorWithoutErrorCapture != workflow, "CI selector stderr fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: selectorWithoutErrorCapture).isEmpty,
            "The CI gate must capture selector diagnostics without emitting untrusted data"
        )
        let wrongCIURLKey = workflow.replacingOccurrences(
            of: "printf 'ci_run_url=%s\\n' \"$CI_RUN_URL\"",
            with: "printf 'url=%s\\n' \"$CI_RUN_URL\""
        )
        #expect(wrongCIURLKey != workflow, "CI run URL output fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: wrongCIURLKey).isEmpty,
            "The CI gate must expose the ci_run_url output"
        )
        let ciSummaryBlock = """
                  {
                    echo "## Required master CI"
                    printf -- '- run ID: %s\\n' "$CI_RUN_ID"
                    printf -- '- run URL: %s\\n' "$CI_RUN_URL"
                  } >> "$GITHUB_STEP_SUMMARY"
        """
        let missingCISummary = workflow.replacingOccurrences(
            of: ciSummaryBlock,
            with: "          echo \"CI summary removed\""
        )
        #expect(missingCISummary != workflow, "CI summary removal fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: missingCISummary).isEmpty,
            "The CI gate must record the selected run in the step summary"
        )

        let focusedCommands = Self.releaseSpecificTestCommands
        for command in focusedCommands {
            let missingFilter = workflow.replacingOccurrences(
                of: "          \(command)\n",
                with: "          swift test -c release --no-parallel\n"
            )
            #expect(missingFilter != workflow, "Focused filter removal fixture must apply: \(command)")
            #expect(
                !releaseWorkflowViolations(in: missingFilter).isEmpty,
                "Removing either release-specific filter must be rejected: \(command)"
            )
        }

        let exactUnfilteredCommand = workflow.replacingOccurrences(
            of: "          \(focusedCommands[0])\n",
            with: "          swift test -c release\n"
        )
        #expect(exactUnfilteredCommand != workflow, "Exact unfiltered Release fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: exactUnfilteredCommand).isEmpty,
            "An exact unfiltered swift test -c release command must be rejected"
        )

        let productSuite = workflow.replacingOccurrences(
            of: "--filter GitHubAutomationArchitectureTests",
            with: "--filter PortfolioTests"
        )
        #expect(productSuite != workflow, "Product-suite replacement fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: productSuite).isEmpty,
            "A product suite must not replace a release-specific suite"
        )

        let thirdSwiftTestCommand =
            "swift test -c release --filter EncryptedSQLiteLedgerRepositoryTests --no-parallel"
        let packageRun =
            "        run: |\n          set -euo pipefail\n          ./script/package_release.sh --local\n"
        let packageRunWithThirdTest =
            "        run: |\n          set -euo pipefail\n          \(thirdSwiftTestCommand)\n          ./script/package_release.sh --local\n"
        let thirdSwiftTest = workflow.replacingOccurrences(
            of: packageRun,
            with: packageRunWithThirdTest
        )
        #expect(thirdSwiftTest != workflow, "Third swift test fixture must apply")
        #expect(
            literalRunBlocks(in: thirdSwiftTest)
                .flatMap { normalizedActiveShellLines(in: $0) }
                .contains(thirdSwiftTestCommand),
            "Third swift test fixture must be parsed as an active command"
        )
        #expect(
            literalRunBlocks(in: thirdSwiftTest).count == literalRunBlocks(in: workflow).count,
            "Third swift test fixture must preserve the workflow run blocks"
        )
        #expect(
            bashSyntaxFailures(in: thirdSwiftTest).isEmpty,
            "Third swift test fixture must remain valid Bash"
        )
        #expect(
            !releaseWorkflowViolations(in: thirdSwiftTest).isEmpty,
            "A third swift test command must be rejected"
        )

        let wrapperSwiftTestCommands: [(
            name: String,
            yamlCommand: String,
            activeCommand: String
        )] = [
            (
                "multiline env",
                "env FOO=bar \\" + "\n            \(thirdSwiftTestCommand)",
                "env FOO=bar \(thirdSwiftTestCommand)"
            ),
            ("command", "command \(thirdSwiftTestCommand)", "command \(thirdSwiftTestCommand)"),
            ("xcrun", "xcrun \(thirdSwiftTestCommand)", "xcrun \(thirdSwiftTestCommand)"),
            ("nice", "nice \(thirdSwiftTestCommand)", "nice \(thirdSwiftTestCommand)"),
        ]
        for wrapper in wrapperSwiftTestCommands {
            let packageRunWithWrappedTest =
                "        run: |\n          set -euo pipefail\n          \(wrapper.yamlCommand)\n          ./script/package_release.sh --local\n"
            let wrappedSwiftTest = workflow.replacingOccurrences(
                of: packageRun,
                with: packageRunWithWrappedTest
            )
            #expect(
                wrappedSwiftTest != workflow,
                "Wrapped swift test fixture must apply: \(wrapper.name)"
            )
            let wrappedActiveCommands = literalRunBlocks(in: wrappedSwiftTest)
                .flatMap { normalizedActiveShellLines(in: $0) }
            #expect(
                wrappedActiveCommands.contains(wrapper.activeCommand),
                "Wrapped swift test fixture must be parsed as active: \(wrapper.name)"
            )
            #expect(
                literalRunBlocks(in: wrappedSwiftTest).count == literalRunBlocks(in: workflow).count,
                "Wrapped swift test fixture must preserve run blocks: \(wrapper.name)"
            )
            #expect(
                bashSyntaxFailures(in: wrappedSwiftTest).isEmpty,
                "Wrapped swift test fixture must remain valid Bash: \(wrapper.name)"
            )
            #expect(
                !releaseWorkflowViolations(in: wrappedSwiftTest).isEmpty,
                "A wrapped third swift test command must be rejected: \(wrapper.name)"
            )
        }

        let bashCTestCommand = "bash -c 'swift test -c release --no-parallel'"
        let packageRunWithBashCTest =
            "        run: |\n          set -euo pipefail\n          \(bashCTestCommand)\n          ./script/package_release.sh --local\n"
        let bashCTest = workflow.replacingOccurrences(
            of: packageRun,
            with: packageRunWithBashCTest
        )
        #expect(bashCTest != workflow, "bash-c swift test fixture must apply")
        #expect(
            literalRunBlocks(in: bashCTest)
                .flatMap { normalizedActiveShellLines(in: $0) }
                .contains(bashCTestCommand),
            "bash-c swift test fixture must be parsed as active"
        )
        #expect(
            bashSyntaxFailures(in: bashCTest).isEmpty,
            "bash-c swift test fixture must remain valid Bash"
        )
        #expect(
            !releaseWorkflowViolations(in: bashCTest).isEmpty,
            "Any active bash-c command must be rejected"
        )

        let bashCPayload = "-c 'swift test -c release --no-parallel'"
        let multilineBashCCommands: [(
            name: String,
            yamlCommand: String,
            activeCommand: String
        )] = [
            (
                "multiline bash-c",
                "bash \\" + "\n            \(bashCPayload)",
                "bash \(bashCPayload)"
            ),
            (
                "nested wrappers with multiline bash-c",
                "env FOO=bar command nice bash \\" + "\n            \(bashCPayload)",
                "env FOO=bar command nice bash \(bashCPayload)"
            ),
        ]
        for fixture in multilineBashCCommands {
            let packageRunWithMultilineBashC =
                "        run: |\n          set -euo pipefail\n          \(fixture.yamlCommand)\n          ./script/package_release.sh --local\n"
            let multilineBashC = workflow.replacingOccurrences(
                of: packageRun,
                with: packageRunWithMultilineBashC
            )
            #expect(multilineBashC != workflow, "Fixture must apply: \(fixture.name)")
            let multilineActiveCommands = literalRunBlocks(in: multilineBashC)
                .flatMap { normalizedActiveShellLines(in: $0) }
            #expect(
                multilineActiveCommands.contains(fixture.activeCommand),
                "Fixture must parse as one normalized active command: \(fixture.name)"
            )
            #expect(
                bashSyntaxFailures(in: multilineBashC).isEmpty,
                "Fixture must remain valid Bash 3.2: \(fixture.name)"
            )
            #expect(
                !releaseWorkflowViolations(in: multilineBashC).isEmpty,
                "Multiline or nested bash-c must be rejected: \(fixture.name)"
            )
        }

        let quotedBashCDiagnostic = "echo \"bash -c 'swift test -c release --no-parallel'\""
        let packageRunWithQuotedBashC =
            "        run: |\n          set -euo pipefail\n          \(quotedBashCDiagnostic)\n          ./script/package_release.sh --local\n"
        let quotedBashC = workflow.replacingOccurrences(
            of: packageRun,
            with: packageRunWithQuotedBashC
        )
        #expect(quotedBashC != workflow, "Quoted bash-c diagnostic fixture must apply")
        #expect(
            literalRunBlocks(in: quotedBashC)
                .flatMap { normalizedActiveShellLines(in: $0) }
                .contains(quotedBashCDiagnostic),
            "Quoted bash-c diagnostic fixture must be parsed as active shell data"
        )
        #expect(
            bashSyntaxFailures(in: quotedBashC).isEmpty,
            "Quoted bash-c diagnostic fixture must remain valid Bash"
        )
        #expect(
            releaseWorkflowViolations(in: quotedBashC).isEmpty,
            "Quoted bash-c diagnostic data must not be treated as execution"
        )

        let renamedFocusedStep = workflow.replacingOccurrences(
            of: "      - name: Run release-specific tests\n",
            with: "      - name: Run selected Release tests\n"
        )
        #expect(renamedFocusedStep != workflow, "Focused step rename fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: renamedFocusedStep).isEmpty,
            "The release-specific test step name is part of the contract"
        )

        let stepsHeaderRange = try #require(workflow.range(of: "    steps:\n"))
        let focusedStepOutsideSteps = workflow.replacingOccurrences(
            of: "    steps:\n",
            with: "    unrelated:\n",
            options: [],
            range: stepsHeaderRange
        )
        #expect(focusedStepOutsideSteps != workflow, "Focused step scope fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: focusedStepOutsideSteps).isEmpty,
            "A same-named focused step outside jobs.internal-release.steps must be rejected"
        )

        let gateHeader = "      - name: Require successful master CI\n"
        let testsHeader = "      - name: Run release-specific tests\n"
        let packageHeader = "      - name: Package ad-hoc arm64 release\n"
        let extractHeader = "      - name: Extract and verify archive\n"
        let gateStart = try #require(workflow.range(of: gateHeader))
        let testsStart = try #require(
            workflow.range(
                of: testsHeader,
                range: gateStart.upperBound..<workflow.endIndex
            )
        )
        let gateBlock = String(workflow[gateStart.lowerBound..<testsStart.lowerBound])
        let withoutGate = workflow.replacingCharacters(
            in: gateStart.lowerBound..<testsStart.lowerBound,
            with: ""
        )
        let extractStart = try #require(withoutGate.range(of: extractHeader))
        let gateAfterPackage = withoutGate.replacingCharacters(
            in: extractStart.lowerBound..<extractStart.lowerBound,
            with: gateBlock
        )
        #expect(gateAfterPackage != workflow, "CI gate order fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: gateAfterPackage).isEmpty,
            "The CI gate must run before packaging"
        )

        let focusedStart = try #require(workflow.range(of: testsHeader))
        let packageStart = try #require(
            workflow.range(
                of: packageHeader,
                range: focusedStart.upperBound..<workflow.endIndex
            )
        )
        let focusedBlock = String(workflow[focusedStart.lowerBound..<packageStart.lowerBound])
        let withoutFocusedStep = workflow.replacingCharacters(
            in: focusedStart.lowerBound..<packageStart.lowerBound,
            with: ""
        )
        let gateInWithoutFocused = try #require(withoutFocusedStep.range(of: gateHeader))
        let focusedBeforeGate = withoutFocusedStep.replacingCharacters(
            in: gateInWithoutFocused.lowerBound..<gateInWithoutFocused.lowerBound,
            with: focusedBlock
        )
        #expect(focusedBeforeGate != workflow, "Focused step order fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: focusedBeforeGate).isEmpty,
            "Release-specific tests must run after the successful master CI gate"
        )

        let publishEnvBlock = "          GH_TOKEN: ${{ github.token }}\n          RELEASE_NOTES: ${{ inputs.release_notes }}"
        let publishWithWrongToken = workflow.replacingOccurrences(
            of: publishEnvBlock,
            with: publishEnvBlock.replacingOccurrences(
                of: "GH_TOKEN: ${{ github.token }}",
                with: "GH_TOKEN: ${{ secrets.RELEASE_TOKEN }}"
            )
        )
        #expect(publishWithWrongToken != workflow, "Publish token mismatch fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: publishWithWrongToken).isEmpty,
            "Publish verification must use the direct job token"
        )

        let unauthenticatedTagCheck = workflow.replacingOccurrences(
            of: "gh api --include \"/repos/$GITHUB_REPOSITORY/git/ref/tags/$TAG\" >\"$TAG_RESPONSE\" 2>&1",
            with: "git ls-remote --exit-code --tags origin \"refs/tags/$TAG\" >\"$TAG_RESPONSE\" 2>&1"
        )
        #expect(unauthenticatedTagCheck != workflow, "Tag API mutation fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: unauthenticatedTagCheck).isEmpty,
            "An unauthenticated private-origin tag check must be rejected"
        )

        let permissiveTagStatus = workflow.replacingOccurrences(
            of: "if ! grep -Eq '^HTTP/[0-9.]+ 404 ' \"$TAG_RESPONSE\"; then",
            with: "if ! grep -Eq '^HTTP/[0-9.]+ (403|404) ' \"$TAG_RESPONSE\"; then"
        )
        #expect(permissiveTagStatus != workflow, "Tag status mutation fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: permissiveTagStatus).isEmpty,
            "Only an HTTP 404 may mean an absent tag"
        )

        let permissiveReleaseStatus = workflow.replacingOccurrences(
            of: "if ! grep -Eq '^HTTP/[0-9.]+ 404 ' \"$RELEASE_RESPONSE\"; then",
            with: "if ! grep -Eq '^HTTP/[0-9.]+ (403|404) ' \"$RELEASE_RESPONSE\"; then"
        )
        #expect(permissiveReleaseStatus != workflow, "Release status mutation fixture must apply")
        #expect(
            !releaseWorkflowViolations(in: permissiveReleaseStatus).isEmpty,
            "Only an HTTP 404 may mean an absent release"
        )

        let invertedPrerelease = workflow.replacingOccurrences(
            of: "[[ \"$INPUT_PRERELEASE\" == \"true\" ]]",
            with: "[[ \"$INPUT_PRERELEASE\" == \"false\" ]]"
        )
        #expect(
            !releaseWorkflowViolations(in: invertedPrerelease).isEmpty,
            "Only an explicit true prerelease input may add --prerelease"
        )

        let publishMarker = "__PUBLISH_ORDER_MARKER__"
        let publishAfterReview = workflow
            .replacingOccurrences(
                of: "gh release create \"$TAG\" \"$ARCHIVE\"",
                with: publishMarker
            )
            .replacingOccurrences(
                of: "gh release view \"$TAG\"",
                with: "gh release create \"$TAG\" \"$ARCHIVE\""
            )
            .replacingOccurrences(
                of: publishMarker,
                with: "gh release view \"$TAG\""
            )
        #expect(
            !releaseWorkflowViolations(in: publishAfterReview).isEmpty,
            "Release creation must precede read-only release verification"
        )

        let destructiveCommands = [
            "gh release delete \"$TAG\" --yes",
            "gh release edit \"$TAG\" --title overwritten",
            "gh release upload \"$TAG\" \"$ARCHIVE\" --clobber",
            "git tag -f \"$TAG\" \"$MASTER_SHA\"",
            "git tag --force \"$TAG\" \"$MASTER_SHA\"",
            "git update-ref \"refs/tags/$TAG\" \"$MASTER_SHA\"",
            "git push origin \"refs/tags/$TAG\"",
            "gh api --method DELETE \"/repos/$GITHUB_REPOSITORY/releases/123\"",
            "gh api -X PATCH \"/repos/$GITHUB_REPOSITORY/git/refs/tags/$TAG\"",
        ]
        for command in destructiveCommands {
            let destructiveHistory = workflow.replacingOccurrences(
                of: "          \"${RELEASE_ARGS[@]}\"",
                with: "          \(command)\n          \"${RELEASE_ARGS[@]}\""
            )
            #expect(
                !releaseWorkflowViolations(in: destructiveHistory).isEmpty,
                "Destructive release history command must be rejected: \(command)"
            )
        }

        let missingFailureSummary = workflow.replacingOccurrences(
            of: "$GITHUB_STEP_SUMMARY",
            with: "$REMOVED_STEP_SUMMARY"
        )
        #expect(
            !releaseWorkflowViolations(in: missingFailureSummary).isEmpty,
            "Partial publication failures must write the job summary"
        )
        let recoveryGuidance = "人工确认后补传附件或删除未发布 Release；禁止移动 tag；不会自动清理"
        let missingRecoveryGuidance = workflow.replacingOccurrences(
            of: recoveryGuidance,
            with: "manual recovery required"
        )
        #expect(
            !releaseWorkflowViolations(in: missingRecoveryGuidance).isEmpty,
            "Partial publication failures must preserve recovery guidance"
        )
        let acceptsDraft = workflow.replacingOccurrences(
            of: ".isDraft == false",
            with: ".isDraft == true"
        )
        #expect(
            !releaseWorkflowViolations(in: acceptsDraft).isEmpty,
            "Published releases must not remain drafts"
        )
        let ignoresPrereleaseState = workflow.replacingOccurrences(
            of: ".isPrerelease == $expected_prerelease",
            with: ".isPrerelease == true"
        )
        #expect(
            !releaseWorkflowViolations(in: ignoresPrereleaseState).isEmpty,
            "Published prerelease state must match the input"
        )
    }

    // Reviewed release.yml contract checks; this is intentionally not a general YAML or shell parser.
    private func releaseWorkflowViolations(in workflow: String) -> [String] {
        let lines = activeYAMLLines(in: workflow)
        let source = lines.map(\.text).joined(separator: "\n")
        var violations: [String] = []
        func require(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() { violations.append(message) }
        }

        let runBlocks = literalRunBlocks(in: workflow)
        require(!runBlocks.isEmpty, "run blocks")
        let activeRunHeaders = lines.filter {
            $0.text == "run: |" || $0.text.hasPrefix("run: >")
        }
        require(
            activeRunHeaders.count == runBlocks.count
                && activeRunHeaders.allSatisfy { $0.text == "run: |" },
            "all active run steps must use literal blocks"
        )
        for (index, block) in runBlocks.enumerated() {
            let commands = activeShellLines(in: block)
            require(commands.first == "set -euo pipefail", "run block \(index) strict mode")
            require(!commands.contains(where: containsEvalCommand), "run block \(index) eval")
            let normalizedCommands = normalizedActiveShellLines(in: block)
            let hasBashC = normalizedCommands.contains { command in
                activeShellCommandSegments(in: command).contains { segment in
                    shellWordsExecuteBashC(shellWords(in: segment))
                }
            }
            require(!hasBashC, "run block \(index) bash-c")
        }
        let shellCommands = runBlocks.flatMap { normalizedActiveShellLines(in: $0) }
        for block in runBlocks {
            for reason in destructiveReleaseHistoryReasons(in: block) {
                violations.append("immutable release history: \(reason)")
            }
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
                == ["actions": "read", "contents": "write"],
            "release permissions"
        )
        let permissionMappings = lines.indices.compactMap { index in
            lines[index].text == "permissions:" ? directMapping(below: index, in: lines) : nil
        }
        require(
            permissionMappings.filter { $0.values.contains("write") }
                == [["actions": "read", "contents": "write"]],
            "write scope"
        )
        require(directHeaders(below: ["jobs"], in: lines) == ["internal-release"], "single job")
        require(directScalar(named: "runs-on", below: ["jobs", "internal-release"], in: lines) == "macos-15", "runner")
        require(directScalar(named: "timeout-minutes", below: ["jobs", "internal-release"], in: lines) == "45", "timeout")
        require(source.contains("group: release-${{ inputs.version }}"), "concurrency group")
        require(source.contains("cancel-in-progress: false"), "concurrency cancellation")
        require(
            directMapping(at: ["defaults", "run"], in: lines) == ["shell": "bash"],
            "default Bash shell"
        )

        let checkout = "actions/checkout@9c091bb21b7c1c1d1991bb908d89e4e9dddfe3e0"
        let upload = "actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a"
        let actions = actionReferences(in: workflow)
        require(actions == [checkout, upload], "action allowlist")
        require(source.contains("ref: master"), "checkout ref")
        require(source.contains("fetch-depth: 0"), "checkout history")
        require(
            stepDirectMapping(named: "Check out master", header: "with", in: workflow)?["persist-credentials"]
                == "false",
            "checkout persisted credentials"
        )
        require(!source.contains("pull_request_target"), "unsafe trigger")

        let swiftCommandIndices = shellCommands.indices.filter {
            containsActiveSwiftCommand(shellCommands[$0])
        }
        let expectedFirstSwift = "SWIFT_OUTPUT=\"$(swift --version)\""
        let xcodeSelection = "sudo xcode-select -s \"$SELECTED_XCODE/Contents/Developer\""
        let swiftVersionParsePrefix = "SWIFT_VERSION=\"$(sed"
        let minimumVersionGuard = "if (( SWIFT_MAJOR < 6 || (SWIFT_MAJOR == 6 && SWIFT_MINOR < 2) )); then"
        guard let firstSwift = swiftCommandIndices.first,
              let selectionIndex = shellCommands.firstIndex(of: xcodeSelection),
              let parseIndex = shellCommands.firstIndex(where: { $0.hasPrefix(swiftVersionParsePrefix) }),
              let guardIndex = shellCommands.firstIndex(of: minimumVersionGuard) else {
            violations.append("complete Swift toolchain activation sequence")
            return violations
        }
        require(shellCommands[firstSwift] == expectedFirstSwift, "first active Swift command")
        require(selectionIndex < firstSwift, "xcode-select before first Swift command")
        require(firstSwift < parseIndex && parseIndex < guardIndex, "Swift version parse and guard order")
        for laterSwift in swiftCommandIndices.dropFirst() {
            require(guardIndex < laterSwift, "minimum Swift version guard before later Swift command")
        }

        let requiredSource = [
            "CFBundleShortVersionString", "CFBundleVersion", "refs/tags/$TAG",
            "[[ ! \"$BUILD_NUMBER\" =~ ^[1-9][0-9]*$ ]]",
            "gh api --include \"/repos/$GITHUB_REPOSITORY/releases/tags/$TAG\"", "HTTP 404",
            "MASTER_SHA=\"$(git rev-parse HEAD)\"", "printf 'version=%s", "printf 'build=%s",
            "printf 'tag=%s", "printf 'master_sha=%s", "printf 'archive=%s",
            "- name: Run release-specific tests",
        ] + Self.releaseSpecificTestCommands + [
            "./script/package_release.sh --local", "unzip",
            "./script/verify_release_bundle.sh --local", "lipo -archs", "= \"arm64\"",
            "if-no-files-found: error", "retention-days: 30", "arm64-internal",
            "--notes-file", "--generate-notes",
            "--prerelease", "gh release create \"$TAG\" \"$ARCHIVE\"", "--target \"$MASTER_SHA\"",
            "--title \"Prism $TAG\"", "Prism-$VERSION-$BUILD_NUMBER.zip",
        ]
        for required in requiredSource {
            require(source.contains(required), "missing release contract: \(required)")
        }
        require(!source.contains("git push"), "must not push tag")
        require(!source.contains("git ls-remote"), "must not query private tags without GH_TOKEN")
        require(source.contains("gh release view \"$TAG\""), "release verification")

        let releaseStepsPath = ["jobs", "internal-release", "steps"]
        let ciGateSteps = stepRunCommands(
            named: "Require successful master CI",
            below: releaseStepsPath,
            in: lines
        )
        require(ciGateSteps.count == 1, "jobs.internal-release.steps exact CI gate")
        require(
            stepDirectMapping(
                named: "Require successful master CI",
                below: releaseStepsPath,
                header: "env",
                in: lines
            ) == [
                "GH_TOKEN": "${{ github.token }}",
                "MASTER_SHA": "${{ steps.metadata.outputs.master_sha }}",
            ],
            "CI gate direct environment"
        )
        if let ciGateCommands = ciGateSteps.first {
            let ciGate = ciGateCommands.joined(separator: "\n")
            let workflowRunsEndpoint = "/repos/$GITHUB_REPOSITORY/actions/workflows/ci.yml/runs?branch=master&event=push&status=success&head_sha=$MASTER_SHA&per_page=100"
            require(
                ciGate.contains("CI_RESPONSE=\"$(mktemp \"$RUNNER_TEMP/prism-master-ci.XXXXXX\")\"")
                    && ciGate.contains("gh api \"\(workflowRunsEndpoint)\" >\"$CI_RESPONSE\""),
                "exact successful master CI API query"
            )
            require(
                ciGate.contains("CI_FILTER_ERRORS=\"$(mktemp \"$RUNNER_TEMP/prism-master-ci-filter.XXXXXX\")\"")
                    && ciGate.contains("CI_RUN=\"$(jq -er")
                    && ciGate.contains("--arg sha \"$MASTER_SHA\"")
                    && ciGate.contains("--arg repo \"$GITHUB_REPOSITORY\"")
                    && ciGate.contains("-f script/select_successful_master_ci.jq")
                    && ciGate.contains("\"$CI_RESPONSE\" 2>\"$CI_FILTER_ERRORS\"")
                    && ciGate.contains("CI_FILTER_STATUS=$?"),
                "reviewed exact-SHA CI selector invocation"
            )
            let invalidRun = shellIfBranches(
                condition: "if (( CI_FILTER_STATUS != 0 )) || [[ -z \"$CI_RUN\" ]]; then",
                in: ciGate
            )
            require(
                ciGate.contains("set +e\nCI_RUN=\"$(jq -er")
                    && ciGate.contains("CI_FILTER_STATUS=$?\nset -e")
                    && invalidRun?.thenLines.contains(where: { $0.contains("::error::") }) == true
                    && invalidRun?.thenLines.contains("exit 1") == true
                    && invalidRun?.elseLines.isEmpty == true,
                "invalid or missing successful CI run must fail closed"
            )
            require(
                ciGate.contains("CI_RUN_ID=\"$(jq -er '.id' <<< \"$CI_RUN\")\"")
                    && ciGate.contains("CI_HEAD_SHA=\"$(jq -er '.head_sha' <<< \"$CI_RUN\")\"")
                    && ciGate.contains("CI_RUN_URL=\"$(jq -er '.html_url' <<< \"$CI_RUN\")\"")
                    && ciGate.contains("EXPECTED_CI_RUN_URL=\"https://github.com/$GITHUB_REPOSITORY/actions/runs/$CI_RUN_ID\""),
                "CI run identity parsing"
            )
            for (condition, contract) in [
                ("if [[ ! \"$CI_RUN_ID\" =~ ^[1-9][0-9]*$ ]]; then", "CI run ID must be a positive integer"),
                ("if [[ \"$CI_HEAD_SHA\" != \"$MASTER_SHA\" ]]; then", "CI run SHA must match master"),
                ("if [[ \"$CI_RUN_URL\" != \"$EXPECTED_CI_RUN_URL\" ]]; then", "CI run URL must match its repository and ID"),
            ] {
                let branches = shellIfBranches(condition: condition, in: ciGate)
                require(
                    branches?.thenLines.contains(where: { $0.contains("::error::") }) == true
                        && branches?.thenLines.contains("exit 1") == true
                        && branches?.elseLines.isEmpty == true,
                    contract
                )
            }
            require(
                ciGate.contains("printf 'ci_run_id=%s\\n' \"$CI_RUN_ID\"")
                    && ciGate.contains("printf 'ci_run_url=%s\\n' \"$CI_RUN_URL\"")
                    && !ciGate.contains("printf 'url=%s\\n'")
                    && ciGate.contains(">> \"$GITHUB_OUTPUT\"")
                    && ciGate.contains("## Required master CI")
                    && ciGate.contains("- run ID: %s")
                    && ciGate.contains("- run URL: %s")
                    && ciGate.contains(">> \"$GITHUB_STEP_SUMMARY\""),
                "CI gate outputs and visible summary"
            )
        }
        let expectedReleaseTestCommands = [Self.releaseSpecificTestRunCommands]
        let releaseTestSteps = stepRunCommands(
            named: "Run release-specific tests",
            below: releaseStepsPath,
            in: lines
        )
        require(
            releaseTestSteps == expectedReleaseTestCommands,
            "jobs.internal-release.steps exact release-specific test commands"
        )
        let expectedActiveSwiftTestCommands = Self.releaseSpecificTestCommands
        let activeSwiftTestCommands = shellCommands.filter { command in
            activeShellCommandSegments(in: command).contains { segment in
                shellWordsExecuteSwiftTest(shellWords(in: segment))
            }
        }
        require(
            activeSwiftTestCommands == expectedActiveSwiftTestCommands,
            "Release workflow exact global active swift test commands"
        )
        let forbiddenUnfilteredTestCommands = [
            "swift test -c release",
            "swift test -c release --no-parallel",
        ]
        require(
            forbiddenUnfilteredTestCommands.allSatisfy { !shellCommands.contains($0) },
            "Release workflow must not run an unfiltered Release test suite"
        )
        require(
            stepDirectMapping(
                named: "Validate release metadata and availability",
                below: releaseStepsPath,
                header: "env",
                in: lines
            )?["GH_TOKEN"] == "${{ github.token }}",
            "metadata direct GH_TOKEN"
        )
        require(
            stepDirectMapping(
                named: "Create and verify GitHub release",
                below: releaseStepsPath,
                header: "env",
                in: lines
            )?["GH_TOKEN"] == "${{ github.token }}",
            "publish direct GH_TOKEN"
        )

        let metadataSteps = stepRunCommands(
            named: "Validate release metadata and availability",
            below: releaseStepsPath,
            in: lines
        )
        guard metadataSteps.count == 1 else {
            violations.append("jobs.internal-release.steps metadata run block")
            return violations
        }
        let metadata = metadataSteps[0].joined(separator: "\n")
        require(
            !metadata.contains("git ls-remote"),
            "metadata tag check must not use an unauthenticated git remote"
        )
        let tagAPICommand = "gh api --include \"/repos/$GITHUB_REPOSITORY/git/ref/tags/$TAG\" >\"$TAG_RESPONSE\" 2>&1"
        require(
            metadata.contains("TAG_RESPONSE=\"$(mktemp \"$RUNNER_TEMP/prism-tag-api.XXXXXX\")\"")
                && metadata.contains("set +e\n\(tagAPICommand)\nTAG_STATUS=$?\nset -e"),
            "authenticated tag ref response capture"
        )
        let tagExistsBranches = shellIfBranches(
            condition: "if (( TAG_STATUS == 0 )); then",
            in: metadata
        )
        require(
            tagExistsBranches?.thenLines.contains(where: { $0.contains("already exists") }) == true
                && tagExistsBranches?.thenLines.contains("exit 1") == true
                && tagExistsBranches?.elseLines.isEmpty == true,
            "successful tag ref lookup must reject duplicates"
        )
        let tagMissingCondition = "if ! grep -Eq '^HTTP/[0-9.]+ 404 ' \"$TAG_RESPONSE\"; then"
        let tagMissingBranches = shellIfBranches(
            condition: tagMissingCondition,
            in: metadata
        )
        require(
            tagMissingBranches?.thenLines.contains("cat \"$TAG_RESPONSE\" >&2") == true
                && tagMissingBranches?.thenLines.contains("exit 1") == true
                && tagMissingBranches?.thenLines.contains(where: {
                    $0.contains("only HTTP 404 means absent")
                }) == true
                && tagMissingBranches?.elseLines.isEmpty == true,
            "only HTTP 404 may mean an absent tag"
        )
        let releaseMissingCondition = "if ! grep -Eq '^HTTP/[0-9.]+ 404 ' \"$RELEASE_RESPONSE\"; then"
        let releaseMissingBranches = shellIfBranches(
            condition: releaseMissingCondition,
            in: metadata
        )
        require(
            releaseMissingBranches?.thenLines.contains("exit 1") == true
                && releaseMissingBranches?.thenLines.contains(where: {
                    $0.contains("only HTTP 404 means absent")
                }) == true
                && releaseMissingBranches?.elseLines.isEmpty == true,
            "only HTTP 404 may mean an absent release"
        )
        require(
            metadata.contains("supported_semver() {")
                && metadata.contains("if ! supported_semver \"$VERSION\"; then")
                && metadata.contains("supported SemVer without v prefix or build metadata"),
            "supported SemVer validator"
        )

        let publishSteps = stepRunCommands(
            named: "Create and verify GitHub release",
            below: releaseStepsPath,
            in: lines
        )
        guard publishSteps.count == 1 else {
            violations.append("jobs.internal-release.steps publish run block")
            return violations
        }
        let publish = publishSteps[0].joined(separator: "\n")
        let warning = "内部测试包：ad-hoc 签名，仅支持 Apple Silicon arm64；未经过 Developer ID 签名和 Apple notarization，不可作为公开商业发行包。"
        require(
            activeShellLines(in: publish).contains("WARNING='\(warning)'"),
            "exact internal release warning"
        )
        let prereleaseBranches = shellIfBranches(
            condition: "if [[ \"$INPUT_PRERELEASE\" == \"true\" ]]; then",
            in: publish
        )
        require(
            prereleaseBranches?.thenLines == [
                "EXPECTED_PRERELEASE=true",
                "RELEASE_ARGS+=(--prerelease)",
            ]
                && prereleaseBranches?.elseLines == ["EXPECTED_PRERELEASE=false"],
            "explicit prerelease condition"
        )
        let notesBranches = shellIfBranches(
            condition: "if [[ -n \"$RELEASE_NOTES\" ]]; then",
            in: publish
        )
        require(
            notesBranches?.thenLines.contains(where: {
                $0.hasPrefix("printf '")
                    && $0.contains("\"$WARNING\" \"$RELEASE_NOTES\"")
            }) == true
                && notesBranches?.thenLines.contains("RELEASE_ARGS+=(--notes-file \"$NOTES_FILE\")") == true
                && notesBranches?.elseLines == ["RELEASE_ARGS+=(--generate-notes --notes \"$WARNING\")"],
            "release notes branches"
        )
        let failedCreate = shellIfBranches(
            condition: "if (( CREATE_STATUS != 0 )); then",
            in: publish
        )
        let failedCreateSource = failedCreate?.thenLines.joined(separator: "\n") ?? ""
        let recoveryGuidance = "人工确认后补传附件或删除未发布 Release；禁止移动 tag；不会自动清理"
        require(
            publish.contains("set +e\n\"${RELEASE_ARGS[@]}\"\nCREATE_STATUS=$?\nset -e")
                && failedCreateSource.contains("TAG_STATE=\"unknown (read-only check failed)\"")
                && failedCreateSource.contains("TAG_AUDIT_SHA=\"$(gh api \"/repos/$GITHUB_REPOSITORY/git/ref/tags/$TAG\" --jq '.object.sha' 2>/dev/null)\"")
                && failedCreateSource.contains("TAG_AUDIT_STATUS=$?")
                && failedCreateSource.contains("gh release view")
                && failedCreateSource.contains("isDraft")
                && failedCreateSource.contains("assets")
                && failedCreateSource.contains("TAG_STATE")
                && failedCreateSource.contains("RELEASE_STATE")
                && failedCreateSource.contains("ASSET_STATE")
                && failedCreateSource.contains("::error::")
                && failedCreateSource.contains("可能部分完成")
                && failedCreateSource.contains("$GITHUB_STEP_SUMMARY")
                && failedCreateSource.contains(recoveryGuidance)
                && failedCreateSource.contains("exit 1"),
            "fail-closed partial publication audit"
        )
        require(
            publish.contains("--json tagName,targetCommitish,assets,body,isPrerelease,isDraft")
                && publish.contains("--argjson expected_prerelease \"$EXPECTED_PRERELEASE\"")
                && publish.contains(".isPrerelease == $expected_prerelease")
                && publish.contains(".isDraft == false"),
            "published prerelease and draft verification"
        )
        let remoteTagLookup = "REMOTE_TAG_SHA=\"$(gh api \"/repos/$GITHUB_REPOSITORY/git/ref/tags/$TAG\" --jq '.object.sha' 2>/dev/null)\""
        require(
            publish.contains("set +e\n\(remoteTagLookup)\nREMOTE_TAG_STATUS=$?\nset -e"),
            "authenticated published tag lookup"
        )
        for (condition, contract) in [
            ("if (( REMOTE_TAG_STATUS != 0 )); then", "published tag API failure must fail closed"),
            ("if [[ ! \"$REMOTE_TAG_SHA\" =~ ^[0-9a-f]{40}$ ]]; then", "published tag SHA must be validated"),
            ("if [[ \"$REMOTE_TAG_SHA\" != \"$MASTER_SHA\" ]]; then", "published tag SHA must match master"),
        ] {
            let branches = shellIfBranches(condition: condition, in: publish)
            require(
                branches?.thenLines.contains("exit 1") == true
                    && branches?.thenLines.contains(where: { $0.contains("::error::") }) == true
                    && branches?.elseLines.isEmpty == true,
                contract
            )
        }

        let orderedMarkers = [
            "- name: Validate release metadata and availability",
            "- name: Require successful master CI",
            "- name: Run release-specific tests",
        ] + Self.releaseSpecificTestCommands + [
            "./script/package_release.sh --local",
            "./script/verify_release_bundle.sh --local",
            "actions/upload-artifact@",
            "gh release create \"$TAG\" \"$ARCHIVE\"",
            "gh release view \"$TAG\"",
            remoteTagLookup,
        ]
        var previous: String.Index?
        for marker in orderedMarkers {
            guard let range = source.range(of: marker) else {
                violations.append("missing order marker: \(marker)")
                continue
            }
            if let previous { require(previous < range.lowerBound, "release step order: \(marker)") }
            previous = range.lowerBound
        }
        return violations
    }

    @Test("Governance documentation describes the active GitHub policy")
    func governanceDocumentation() throws {
        let root = repositoryRoot()
        let contributing = try String(
            contentsOf: root.appending(path: "CONTRIBUTING.md"),
            encoding: .utf8
        )
        let pullRequestTemplate = try String(
            contentsOf: root.appending(path: ".github/pull_request_template.md"),
            encoding: .utf8
        )
        let readme = try String(
            contentsOf: root.appending(path: "README.md"),
            encoding: .utf8
        )
        let testing = try String(
            contentsOf: root.appending(path: "docs/TESTING.md"),
            encoding: .utf8
        )
        let ciWorkflow = try String(
            contentsOf: root.appending(path: ".github/workflows/ci.yml"),
            encoding: .utf8
        )
        let releaseWorkflow = try String(
            contentsOf: root.appending(path: ".github/workflows/release.yml"),
            encoding: .utf8
        )

        #expect(
            governanceDocumentationViolations(
                contributing: contributing,
                pullRequestTemplate: pullRequestTemplate,
                readme: readme,
                testing: testing,
                ciWorkflow: ciWorkflow,
                releaseWorkflow: releaseWorkflow
            ).isEmpty
        )

        let canonicalBranchPolicy =
            "远端默认主分支是 `master`，日常开发不得直接 push `master`。"
        let reversedBranchPolicy =
            "远端默认主分支是 `main`，日常开发允许直接 push `master`。"
        let reversedContribution = contributing.replacingOccurrences(
            of: canonicalBranchPolicy,
            with: reversedBranchPolicy
        )
        #expect(reversedContribution != contributing)
        let reversedViolations = governanceDocumentationViolations(
            contributing: reversedContribution,
            pullRequestTemplate: pullRequestTemplate,
            readme: readme,
            testing: testing,
            ciWorkflow: ciWorkflow,
            releaseWorkflow: releaseWorkflow
        )
        #expect(
            reversedViolations.contains(
                "Missing policy from CONTRIBUTING.md: \(canonicalBranchPolicy)"
            ),
            "Reversing the branch policy must violate the documentation contract"
        )

        let contradictionMutations = [
            (document: "README.md", sentence: "远端默认主分支是 `main`。"),
            (document: "CONTRIBUTING.md", sentence: "允许直接 push `master`。"),
            (document: "docs/TESTING.md", sentence: "仓库已经启用强制分支保护。"),
            (document: "README.md", sentence: "仓库采用 `merge commit`。"),
            (document: "CONTRIBUTING.md", sentence: "仓库采用 `rebase merge`。"),
            (document: "docs/TESTING.md", sentence: "远端默认分支是 `main`。"),
        ]
        for mutation in contradictionMutations {
            var mutatedContributing = contributing
            var mutatedReadme = readme
            var mutatedTesting = testing
            switch mutation.document {
            case "CONTRIBUTING.md":
                mutatedContributing += "\n\(mutation.sentence)\n"
            case "README.md":
                mutatedReadme += "\n\(mutation.sentence)\n"
            case "docs/TESTING.md":
                mutatedTesting += "\n\(mutation.sentence)\n"
            default:
                Issue.record("Unexpected mutation document: \(mutation.document)")
            }
            let contradictionViolations = governanceDocumentationViolations(
                contributing: mutatedContributing,
                pullRequestTemplate: pullRequestTemplate,
                readme: mutatedReadme,
                testing: mutatedTesting,
                ciWorkflow: ciWorkflow,
                releaseWorkflow: releaseWorkflow
            )
            #expect(
                contradictionViolations.contains(where: {
                    $0.hasPrefix("Contradictory governance policy")
                }),
                "Natural Markdown contradiction was not rejected in \(mutation.document): \(mutation.sentence)"
            )
        }
        let closedMergeReadme = readme + "\n仓库关闭 `merge commit`。\n"
        let closedMergeViolations = governanceDocumentationViolations(
            contributing: contributing,
            pullRequestTemplate: pullRequestTemplate,
            readme: closedMergeReadme,
            testing: testing,
            ciWorkflow: ciWorkflow,
            releaseWorkflow: releaseWorkflow
        )
        #expect(
            !closedMergeViolations.contains(where: {
                $0.hasPrefix("Contradictory governance policy")
            }),
            "Disabling merge commits must not be treated as adopting merge commits"
        )

        let missingJobReference = contributing.replacingOccurrences(
            of: "`arm64-release`",
            with: "arm64 release"
        )
        #expect(missingJobReference != contributing)
        let missingJobViolations = governanceDocumentationViolations(
            contributing: missingJobReference,
            pullRequestTemplate: pullRequestTemplate,
            readme: readme,
            testing: testing,
            ciWorkflow: ciWorkflow,
            releaseWorkflow: releaseWorkflow
        )
        #expect(
            missingJobViolations.contains(
                "Missing active CI job `arm64-release` from CONTRIBUTING.md"
            ),
            "Removing an active CI job reference must violate the documentation contract"
        )

        let missingInputReference = contributing.replacingOccurrences(
            of: "`release_notes`",
            with: "release notes"
        )
        #expect(missingInputReference != contributing)
        let missingInputViolations = governanceDocumentationViolations(
            contributing: missingInputReference,
            pullRequestTemplate: pullRequestTemplate,
            readme: readme,
            testing: testing,
            ciWorkflow: ciWorkflow,
            releaseWorkflow: releaseWorkflow
        )
        #expect(
            missingInputViolations.contains(
                "Missing active Release input `release_notes` from CONTRIBUTING.md"
            ),
            "Removing an active Release input reference must violate the documentation contract"
        )
    }

    private func governanceDocumentationViolations(
        contributing: String,
        pullRequestTemplate: String,
        readme: String,
        testing: String,
        ciWorkflow: String,
        releaseWorkflow: String
    ) -> [String] {
        var violations: [String] = []
        func require(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() { violations.append(message) }
        }

        let normalizedContributing = normalizedDocumentation(contributing)
        let normalizedReadme = normalizedDocumentation(readme)
        let normalizedTesting = normalizedDocumentation(testing)
        let normalizedTemplate = normalizedDocumentation(pullRequestTemplate)

        let policyContracts: [(document: String, source: String, policies: [String])] = [
            ("CONTRIBUTING.md", normalizedContributing, [
                "远端默认主分支是 `master`，日常开发不得直接 push `master`。",
                "工作分支可直接 push 到远端，并发起以 `master` 为 base 的 Pull Request。",
                "仓库采用 squash-only 合并；一个 Pull Request 在 `master` 上形成一个经整理的提交。",
                "本仓库当前是 Private + GitHub Free，GitHub 无法在服务端阻止有写权限者直接 push `master`；`master-pr-association` 只提供事后失败告警，不会撤销或回滚提交。",
                "Release 只能从 GitHub Actions 手工触发 `workflow_dispatch`，并固定从 `master` 检出。",
            ]),
            ("README.md", normalizedReadme, [
                "Private + GitHub Free 下，PR-only 只是团队约定，无法作为服务器端强制保护。",
                "内部 Release 只从 GitHub Actions 对 `master` 手工触发 `workflow_dispatch`。",
                "该 ZIP 使用 ad-hoc 签名，是非 Developer ID、未公证的内部验证产物，不代表商业发行。",
            ]),
            ("docs/TESTING.md", normalizedTesting, [
                "2026-07-13 已完成从 PR 合入、`master` 全量 CI、内部 Release 到重复版本 fail-closed 的真实远端验收。",
                "Private + GitHub Free 不支持为私有仓库启用 protected branches 或 rulesets，因而无法在服务端阻止有写权限者直接 push `master`。",
                "`master-pr-association` 是提交落到 `master` 后的事后失败告警，不撤销提交，也不等同于分支保护。",
                "重复 version 必须 fail-closed，不得覆盖既有 tag、Release 或附件。",
                "它是非 Developer ID、未 notarized 的内部测试产物，不是商业发行证据。",
                "gh pr checks <PR-number-or-URL> --watch --fail-fast",
                "gh run list --workflow ci.yml --branch master",
                "gh workflow run release.yml --ref master -f version=0.1.0 -f prerelease=true",
            ]),
        ]
        for contract in policyContracts {
            for policy in contract.policies {
                require(
                    contract.source.contains(policy),
                    "Missing policy from \(contract.document): \(policy)"
                )
            }
        }

        let templateContracts = [
            "## 变更范围 <!-- 请描述本次改动、明确不在本次处理的内容，并链接相关 issue。 -->",
            "## 测试 / 验证证据 <!-- 请列出实际运行的命令、结果，以及未执行的验证。 -->",
            "## 隐私与数据边界 <!-- 请说明外发数据变化，并确认无密钥、凭据或真实财务数据。 -->",
            "## 数据迁移与兼容性 <!-- 请说明迁移、兼容性与回滚方案；无影响时填写 N/A。 -->",
            "## 文档 <!-- 请列出已更新的文档；无需更新时填写 N/A。 -->",
        ]
        for contract in templateContracts {
            require(
                normalizedTemplate.contains(contract),
                "Missing actionable pull request template prompt: \(contract)"
            )
        }

        let ciJobNames = directHeaders(
            below: ["jobs"],
            in: activeYAMLLines(in: ciWorkflow)
        )
        require(
            ciJobNames == ["arm64-release", "master-pr-association"],
            "Active CI job names changed: \(ciJobNames)"
        )
        let jobDocuments = [
            ("CONTRIBUTING.md", contributing),
            ("README.md", readme),
            ("docs/TESTING.md", testing),
        ]
        for job in ciJobNames {
            for document in jobDocuments {
                require(
                    document.1.contains("`\(job)`"),
                    "Missing active CI job `\(job)` from \(document.0)"
                )
            }
        }

        let releaseInputNames = directHeaders(
            below: ["on", "workflow_dispatch", "inputs"],
            in: activeYAMLLines(in: releaseWorkflow)
        )
        require(
            releaseInputNames == ["version", "release_notes", "prerelease"],
            "Active Release inputs changed: \(releaseInputNames)"
        )
        let releaseInputDocuments = [
            ("CONTRIBUTING.md", contributing),
            ("docs/TESTING.md", testing),
        ]
        for input in releaseInputNames {
            for document in releaseInputDocuments {
                require(
                    document.1.contains("`\(input)`"),
                    "Missing active Release input `\(input)` from \(document.0)"
                )
            }
        }

        let normalizedGovernanceSource = [
            contributing,
            readme,
            testing,
        ].map(normalizedGovernancePolicy).joined(separator: " ")
        let bannedContradictions = [
            "默认主分支是 main",
            "默认分支是 main",
            "允许直接 push master",
            "允许直接 push 到 master",
            "已经启用强制分支保护",
            "采用 merge commit",
            "采用 rebase merge",
        ]
        for contradiction in bannedContradictions {
            require(
                !normalizedGovernanceSource.contains(contradiction),
                "Contradictory governance policy is active: \(contradiction)"
            )
        }
        return violations
    }

    private func normalizedDocumentation(_ source: String) -> String {
        source.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private func normalizedGovernancePolicy(_ source: String) -> String {
        normalizedDocumentation(
            source.replacingOccurrences(of: "`", with: "")
        ).lowercased()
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

    private func literalRunBlocks(in source: String) -> [String] {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var blocks: [String] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let indent = line.prefix { $0 == " " }.count
            guard line.trimmingCharacters(in: .whitespaces) == "run: |" else {
                index += 1
                continue
            }
            index += 1
            var body: [String] = []
            while index < lines.count {
                let bodyLine = lines[index]
                if bodyLine.trimmingCharacters(in: .whitespaces).isEmpty {
                    body.append("")
                    index += 1
                    continue
                }
                let bodyIndent = bodyLine.prefix { $0 == " " }.count
                guard bodyIndent > indent else { break }
                body.append(String(bodyLine.dropFirst(min(indent + 2, bodyLine.count))))
                index += 1
            }
            blocks.append(body.joined(separator: "\n"))
        }
        return blocks
    }

    private func activeShellLines(in block: String) -> [String] {
        block.split(separator: "\n").compactMap { line in
            let command = line.trimmingCharacters(in: .whitespaces)
            guard !command.isEmpty, !command.hasPrefix("#") else { return nil }
            return command
        }
    }

    private func normalizedActiveShellLines(in block: String) -> [String] {
        var commands: [String] = []
        var continued = ""
        for line in activeShellLines(in: block) {
            let fragment = line.hasSuffix("\\")
                ? String(line.dropLast()).trimmingCharacters(in: .whitespaces)
                : line
            continued += continued.isEmpty ? fragment : " \(fragment)"
            if !line.hasSuffix("\\") {
                commands.append(continued)
                continued = ""
            }
        }
        if !continued.isEmpty { commands.append(continued) }
        return commands
    }

    private func containsEvalCommand(_ line: String) -> Bool {
        line.range(of: #"\beval\b"#, options: .regularExpression) != nil
    }

    private func containsActiveSwiftCommand(_ line: String) -> Bool {
        activeShellCommandSegments(in: line).contains { segment in
            shellWordsExecuteSwift(shellWords(in: segment))
        }
    }

    private func activeShellCommandSegments(in line: String) -> [String] {
        let characters = Array(line)
        var segments = [line]
        var quote: Character?
        var escaped = false
        for index in characters.indices {
            let character = characters[index]
            if escaped {
                escaped = false
                continue
            }
            if character == "\\", quote != "'" {
                escaped = true
                continue
            }
            if character == "'" || character == "\"" {
                if quote == character {
                    quote = nil
                } else if quote == nil {
                    quote = character
                }
                continue
            }
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            if character == "$", next == "(", quote != "'" {
                segments.append(String(characters.dropFirst(index + 2)))
            } else if quote == nil, ";|&(".contains(character) {
                segments.append(String(characters.dropFirst(index + 1)))
            }
        }
        return segments
    }

    private func shellWords(in segment: String) -> [String] {
        var words: [String] = []
        var word = ""
        var quote: Character?
        var escaped = false
        let flush = {
            if !word.isEmpty {
                words.append(word)
                word = ""
            }
        }
        for character in segment {
            if escaped {
                word.append(character)
                escaped = false
                continue
            }
            if character == "\\", quote != "'" {
                escaped = true
                continue
            }
            if character == "'" || character == "\"" {
                if quote == character {
                    quote = nil
                } else if quote == nil {
                    quote = character
                } else {
                    word.append(character)
                }
                continue
            }
            if quote == nil, character.isWhitespace {
                flush()
            } else if quote == nil, ";|&()".contains(character) {
                break
            } else if quote == nil, character == "#", word.isEmpty {
                break
            } else {
                word.append(character)
            }
        }
        flush()
        return words
    }

    private func shellWordsExecuteSwift(_ words: [String]) -> Bool {
        swiftInvocationArguments(in: words) != nil
    }

    private func shellWordsExecuteSwiftTest(_ words: [String]) -> Bool {
        swiftInvocationArguments(in: words)?.first == "test"
    }

    private func shellWordsExecuteBashC(_ words: [String]) -> Bool {
        guard let invocation = unwrappedShellInvocation(in: words),
              invocation.executable == "bash" else {
            return false
        }
        return invocation.arguments.contains { argument in
            argument == "-c"
                || (argument.hasPrefix("-")
                    && !argument.hasPrefix("--")
                    && argument.dropFirst().contains("c"))
        }
    }

    private func swiftInvocationArguments(in words: [String]) -> [String]? {
        guard let invocation = unwrappedShellInvocation(in: words),
              invocation.executable == "swift" else {
            return nil
        }
        return invocation.arguments
    }

    private struct ShellInvocation {
        let executable: String
        let arguments: [String]
    }

    private func unwrappedShellInvocation(in words: [String]) -> ShellInvocation? {
        var index = 0
        while index < words.count, ["!", "if", "then", "do"].contains(words[index]) {
            index += 1
        }
        while index < words.count, isShellAssignment(words[index]) {
            index += 1
        }
        var wrapperDepth = 0
        while index < words.count {
            guard wrapperDepth < words.count else { return nil }
            let wrapperStart = index
            let executable = executableBasename(words[index])
            switch executable {
            case "command":
                index += 1
                while index < words.count, words[index] == "-p" || words[index] == "--" {
                    index += 1
                }
                guard index < words.count, words[index] != "-v", words[index] != "-V" else {
                    return nil
                }
            case "xcrun":
                index += 1
                while index < words.count, words[index].hasPrefix("-") {
                    if ["--find", "-f"].contains(words[index]) { return nil }
                    let consumesValue = ["--sdk", "--toolchain"].contains(words[index])
                        && !words[index].contains("=")
                    index += consumesValue ? 2 : 1
                }
            case "env":
                index += 1
                while index < words.count {
                    if isShellAssignment(words[index]) {
                        index += 1
                    } else if words[index] == "--" {
                        index += 1
                        break
                    } else if words[index].hasPrefix("-") {
                        let consumesValue = ["-u", "--unset", "-C", "--chdir", "-S", "--split-string"]
                            .contains(words[index]) && !words[index].contains("=")
                        index += consumesValue ? 2 : 1
                    } else {
                        break
                    }
                }
            case "nice":
                index += 1
                while index < words.count, words[index].hasPrefix("-") {
                    let consumesValue = ["-n", "--adjustment"].contains(words[index])
                        && !words[index].contains("=")
                    index += consumesValue ? 2 : 1
                }
            default:
                return ShellInvocation(
                    executable: executable,
                    arguments: Array(words.dropFirst(index + 1))
                )
            }
            wrapperDepth += 1
            guard index > wrapperStart else {
                return nil
            }
        }
        return nil
    }

    private func hasSwiftExecutableBasename(_ word: String) -> Bool {
        executableBasename(word) == "swift"
    }

    private func executableBasename(_ word: String) -> String {
        String(word.split(separator: "/", omittingEmptySubsequences: false).last ?? "")
    }

    private func isShellAssignment(_ word: String) -> Bool {
        word.range(
            of: #"^[A-Za-z_][A-Za-z0-9_]*=.*$"#,
            options: .regularExpression
        ) != nil
    }

    private func destructiveReleaseHistoryReasons(in block: String) -> [String] {
        var reasons: [String] = []
        for line in normalizedActiveShellLines(in: block) {
            for segment in activeShellCommandSegments(in: line) {
                let words = executableShellWords(in: segment)
                guard let executable = words.first.map(executableBasename) else { continue }
                let arguments = Array(words.dropFirst())
                let normalized = arguments.joined(separator: " ").lowercased()
                if executable == "gh", arguments.starts(with: ["release", "delete"]) {
                    reasons.append("gh release delete is forbidden")
                }
                if executable == "gh", arguments.starts(with: ["release", "edit"]) {
                    reasons.append("gh release edit is forbidden")
                }
                if executable == "gh", arguments.starts(with: ["release", "upload"]),
                   arguments.contains("--clobber") {
                    reasons.append("gh release upload --clobber is forbidden")
                }
                if executable == "git", arguments.first == "tag",
                   arguments.contains("-f") || arguments.contains("--force") {
                    reasons.append("forced git tags are forbidden")
                }
                if executable == "git", arguments.first == "update-ref",
                   normalized.contains("refs/tags") || normalized.contains("$tag") {
                    reasons.append("git update-ref may not rewrite tags")
                }
                if executable == "git", arguments.first == "push" {
                    reasons.append("git push is forbidden")
                }
                if executable == "gh", arguments.first == "api" {
                    let mutating = normalized.range(
                        of: #"(?:-x[[:space:]]*|--method(?:=|[[:space:]]+))(?:delete|patch)\b"#,
                        options: .regularExpression
                    ) != nil
                    let historyEndpoint = normalized.contains("/releases")
                        || normalized.contains("git/refs/tags")
                        || normalized.contains("refs/tags")
                    if mutating && historyEndpoint {
                        reasons.append("DELETE/PATCH against tag or release APIs is forbidden")
                    }
                }
            }
        }
        return reasons
    }

    private func executableShellWords(in segment: String) -> [String] {
        let words = shellWords(in: segment)
        var index = 0
        while index < words.count, ["!", "if", "then", "do"].contains(words[index]) {
            index += 1
        }
        while index < words.count, isShellAssignment(words[index]) { index += 1 }
        return index < words.count ? Array(words[index...]) : []
    }

    private func stepRunBlock(named name: String, in source: String) -> String? {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let start = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "- name: \(name)"
        }) else { return nil }
        let stepIndent = lines[start].prefix { $0 == " " }.count
        let end = lines[(start + 1)...].firstIndex(where: { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return line.prefix { $0 == " " }.count == stepIndent && trimmed.hasPrefix("- ")
        }) ?? lines.count
        return literalRunBlocks(in: lines[start..<end].joined(separator: "\n")).first
    }

    private func stepRunCommands(
        named name: String,
        below path: [String],
        in lines: [ActiveYAMLLine]
    ) -> [[String]] {
        guard let bounds = nestedBounds(at: path, in: lines) else { return [] }
        let stepIndent = bounds.indent + 2
        return bounds.range.compactMap { start -> [String]? in
            guard lines[start].indent == stepIndent,
                  lines[start].text == "- name: \(name)" else { return nil }
            let end = lines[(start + 1)..<bounds.range.upperBound].firstIndex(where: {
                $0.indent == stepIndent && $0.text.hasPrefix("- ")
            }) ?? bounds.range.upperBound
            guard let run = lines[(start + 1)..<end].firstIndex(where: {
                $0.indent == stepIndent + 2 && $0.text == "run: |"
            }) else { return [] }
            let runIndent = lines[run].indent
            let runEnd = lines[(run + 1)..<end].firstIndex(where: {
                $0.indent <= runIndent
            }) ?? end
            return lines[(run + 1)..<runEnd].map(\.text)
        }
    }

    private func stepDirectMapping(
        named name: String,
        below path: [String],
        header: String,
        in lines: [ActiveYAMLLine]
    ) -> [String: String]? {
        guard let bounds = nestedBounds(at: path, in: lines) else { return nil }
        let stepIndent = bounds.indent + 2
        let matchingSteps = bounds.range.filter {
            lines[$0].indent == stepIndent && lines[$0].text == "- name: \(name)"
        }
        guard matchingSteps.count == 1, let start = matchingSteps.first else { return nil }
        let end = lines[(start + 1)..<bounds.range.upperBound].firstIndex(where: {
            $0.indent == stepIndent && $0.text.hasPrefix("- ")
        }) ?? bounds.range.upperBound
        guard let mappingHeader = lines[(start + 1)..<end].firstIndex(where: {
            $0.indent == stepIndent + 2 && $0.text == "\(header):"
        }) else { return nil }
        let mappingIndent = lines[mappingHeader].indent
        let mappingEnd = lines[(mappingHeader + 1)..<end].firstIndex(where: {
            $0.indent <= mappingIndent
        }) ?? end
        return directMapping(below: mappingHeader, before: mappingEnd, in: lines)
    }

    private func stepDirectMapping(
        named name: String,
        header: String,
        in source: String
    ) -> [String: String]? {
        let sourceLines = source.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let start = sourceLines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "- name: \(name)"
        }) else { return nil }
        let stepIndent = sourceLines[start].prefix { $0 == " " }.count
        let end = sourceLines[(start + 1)...].firstIndex(where: { line in
            line.prefix { $0 == " " }.count == stepIndent
                && line.trimmingCharacters(in: .whitespaces).hasPrefix("- ")
        }) ?? sourceLines.count
        let lines = activeYAMLLines(in: sourceLines[start..<end].joined(separator: "\n"))
        guard let mappingHeader = lines.firstIndex(where: { $0.text == "\(header):" }) else {
            return nil
        }
        return directMapping(below: mappingHeader, in: lines)
    }

    private struct JQSelectorResult {
        let status: Int32
        let standardOutput: String
        let standardError: String
    }

    private func successfulMasterCISelectorFixtureFailures() -> [String] {
        let repository = "wadesheng/Prism"
        let masterSHA = String(repeating: "a", count: 40)
        let otherSHA = String(repeating: "b", count: 40)
        let selector = repositoryRoot().appending(path: "script/select_successful_master_ci.jq")

        func run(
            id: Int,
            sha: String? = nil,
            createdAt: String
        ) -> [String: Any] {
            [
                "id": id,
                "head_sha": sha ?? masterSHA,
                "head_branch": "master",
                "event": "push",
                "status": "completed",
                "conclusion": "success",
                "html_url": "https://github.com/\(repository)/actions/runs/\(id)",
                "created_at": createdAt,
            ]
        }

        let firstRun = run(id: 101, createdAt: "2026-07-13T01:00:00Z")
        let latestRun = run(id: 102, createdAt: "2026-07-13T02:00:00Z")
        let unrelatedRun = run(id: 103, sha: otherSHA, createdAt: "2026-07-13T03:00:00Z")

        var stringID = firstRun
        stringID["id"] = "101"
        var nullField = firstRun
        nullField["conclusion"] = NSNull()
        var otherRepositoryURL = firstRun
        otherRepositoryURL["html_url"] = "https://github.com/other/Prism/actions/runs/101"
        var newlineURL = firstRun
        newlineURL["html_url"] = "https://github.com/\(repository)/actions/runs/101\nci_run_id=999"
        var pullRequestRun = firstRun
        pullRequestRun["event"] = "pull_request"
        var inProgressRun = firstRun
        inProgressRun["status"] = "in_progress"
        var failedRun = firstRun
        failedRun["conclusion"] = "failure"
        var invalidSHA = firstRun
        invalidSHA["head_sha"] = "abc123"
        var newlineCreatedAt = firstRun
        newlineCreatedAt["created_at"] = "2026-07-13T01:00:00Z\nci_run_id=999"
        var nonPositiveID = firstRun
        nonPositiveID["id"] = 0
        nonPositiveID["html_url"] = "https://github.com/\(repository)/actions/runs/0"

        let fixtures: [(name: String, payload: Any, expectedID: Int?)] = [
            ("valid single", ["workflow_runs": [firstRun]], 101),
            ("valid multiple selects latest exact run", ["workflow_runs": [latestRun, unrelatedRun, firstRun]], 102),
            ("root array", [["workflow_runs": [firstRun]]], nil),
            ("workflow_runs object", ["workflow_runs": firstRun], nil),
            ("run is not object", ["workflow_runs": ["invalid"]], nil),
            ("id string", ["workflow_runs": [stringID]], nil),
            ("non-positive id", ["workflow_runs": [nonPositiveID]], nil),
            ("null field", ["workflow_runs": [nullField]], nil),
            ("valid run mixed with null field", ["workflow_runs": [firstRun, nullField]], nil),
            ("invalid SHA", ["workflow_runs": [invalidSHA]], nil),
            ("valid run mixed with invalid SHA", ["workflow_runs": [firstRun, invalidSHA]], nil),
            ("other repository URL", ["workflow_runs": [otherRepositoryURL]], nil),
            ("escaped newline URL", ["workflow_runs": [newlineURL]], nil),
            ("escaped newline created_at", ["workflow_runs": [newlineCreatedAt]], nil),
            ("pull-request run", ["workflow_runs": [pullRequestRun]], nil),
            ("in-progress run", ["workflow_runs": [inProgressRun]], nil),
            ("failed run", ["workflow_runs": [failedRun]], nil),
            ("no exact SHA match", ["workflow_runs": [unrelatedRun]], nil),
        ]

        var failures: [String] = []
        for fixture in fixtures {
            do {
                let payload = try JSONSerialization.data(
                    withJSONObject: fixture.payload,
                    options: [.sortedKeys]
                )
                let result = try runJQSelector(
                    selector: selector,
                    payload: payload,
                    sha: masterSHA,
                    repository: repository
                )
                let output = result.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
                if let expectedID = fixture.expectedID {
                    guard result.status == 0, !output.isEmpty else {
                        failures.append(
                            "\(fixture.name): expected success, status=\(result.status), stderr=\(result.standardError)"
                        )
                        continue
                    }
                    guard let data = output.data(using: .utf8),
                          let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                          (object["id"] as? NSNumber)?.intValue == expectedID else {
                        failures.append("\(fixture.name): expected selected run ID \(expectedID)")
                        continue
                    }
                } else if result.status == 0 || !result.standardOutput.isEmpty {
                    failures.append(
                        "\(fixture.name): malformed/non-matching input must fail without output; status=\(result.status), output=\(output)"
                    )
                }
            } catch {
                failures.append("\(fixture.name): \(error)")
            }
        }
        return failures
    }

    private func runJQSelector(
        selector: URL,
        payload: Data,
        sha: String,
        repository: String
    ) throws -> JQSelectorResult {
        let input = FileManager.default.temporaryDirectory
            .appending(path: "prism-master-ci-selector-\(UUID().uuidString).json")
        try payload.write(to: input, options: .atomic)
        defer { try? FileManager.default.removeItem(at: input) }

        let process = Process()
        let standardOutput = Pipe()
        let standardError = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/jq")
        process.arguments = [
            "-er",
            "--arg", "sha", sha,
            "--arg", "repo", repository,
            "-f", selector.path,
            input.path,
        ]
        process.standardOutput = standardOutput
        process.standardError = standardError
        try process.run()
        process.waitUntilExit()
        return JQSelectorResult(
            status: process.terminationStatus,
            standardOutput: String(
                decoding: standardOutput.fileHandleForReading.readDataToEndOfFile(),
                as: UTF8.self
            ),
            standardError: String(
                decoding: standardError.fileHandleForReading.readDataToEndOfFile(),
                as: UTF8.self
            ).trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func bashSyntaxFailures(in workflow: String) -> [String] {
        literalRunBlocks(in: workflow).enumerated().compactMap { index, script in
            let path = FileManager.default.temporaryDirectory
                .appending(path: "prism-release-run-\(UUID().uuidString).sh")
            do {
                try script.write(to: path, atomically: true, encoding: .utf8)
                defer { try? FileManager.default.removeItem(at: path) }
                let process = Process()
                let errors = Pipe()
                process.executableURL = URL(fileURLWithPath: "/bin/bash")
                process.arguments = ["-n", path.path]
                process.standardError = errors
                try process.run()
                process.waitUntilExit()
                guard process.terminationStatus != 0 else { return nil }
                let detail = String(
                    data: errors.fileHandleForReading.readDataToEndOfFile(),
                    encoding: .utf8
                ) ?? "unknown bash syntax error"
                return "run block \(index): \(detail)"
            } catch {
                return "run block \(index): \(error)"
            }
        }
    }

    private func supportedSemverFixtureFailures(in workflow: String) -> [String] {
        let metadataSteps = stepRunCommands(
            named: "Validate release metadata and availability",
            below: ["jobs", "internal-release", "steps"],
            in: activeYAMLLines(in: workflow)
        )
        guard metadataSteps.count == 1,
              let function = shellFunction(
                named: "supported_semver",
                in: metadataSteps[0].joined(separator: "\n")
              ) else {
            return ["supported_semver function is missing"]
        }
        let script = "\(function)\nsupported_semver \"$1\"\n"
        let path = FileManager.default.temporaryDirectory
            .appending(path: "prism-supported-semver-\(UUID().uuidString).sh")
        do {
            try script.write(to: path, atomically: true, encoding: .utf8)
        } catch {
            return ["unable to write SemVer fixture: \(error)"]
        }
        defer { try? FileManager.default.removeItem(at: path) }

        let fixtures: [(String, Bool)] = [
            ("0.1.0", true),
            ("1.2.3-alpha-beta", true),
            ("1.2.3-rc.1", true),
            ("01.2.3", false),
            ("1.02.3", false),
            ("1.2.03", false),
            ("1.2.3-01", false),
            ("v1.2.3", false),
            ("1.2.3+build", false),
            ("", false),
            ("1.2.3-", false),
            ("1.2.3-alpha..beta", false),
        ]
        return fixtures.compactMap { version, expected in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [path.path, version]
            do {
                try process.run()
                process.waitUntilExit()
                let accepted = process.terminationStatus == 0
                return accepted == expected
                    ? nil
                    : "supported_semver(\(version.debugDescription)) expected \(expected)"
            } catch {
                return "supported_semver(\(version.debugDescription)): \(error)"
            }
        }
    }

    private func shellFunction(named name: String, in block: String) -> String? {
        let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let start = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "\(name)() {"
        }), let end = lines[(start + 1)...].firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "}"
        }) else { return nil }
        return lines[start...end].joined(separator: "\n")
    }

    private func shellCaseArms(for variable: String, in block: String) -> [String: String] {
        let lines = block.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let start = lines.firstIndex(where: {
            $0.trimmingCharacters(in: .whitespaces) == "case \"$\(variable)\" in"
        }) else { return [:] }
        var arms: [String: [String]] = [:]
        var current: String?
        for line in lines[(start + 1)...] {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "esac" { break }
            if trimmed.hasSuffix(")"), !trimmed.contains(" ") {
                current = String(trimmed.dropLast())
                arms[current!, default: []] = []
            } else if trimmed == ";;" {
                current = nil
            } else if let current, !trimmed.isEmpty {
                arms[current, default: []].append(trimmed)
            }
        }
        return arms.mapValues { $0.joined(separator: "\n") }
    }

    private struct ShellIfBranches {
        let thenLines: [String]
        let elseLines: [String]
    }

    private func shellIfBranches(condition: String, in block: String) -> ShellIfBranches? {
        let lines = activeShellLines(in: block)
        guard let start = lines.firstIndex(of: condition) else { return nil }
        var thenLines: [String] = []
        var elseLines: [String] = []
        var inElse = false
        var nestedDepth = 0
        for line in lines[(start + 1)...] {
            if line.hasPrefix("if ") && line.hasSuffix("then") {
                nestedDepth += 1
            } else if line == "fi" {
                if nestedDepth == 0 {
                    return ShellIfBranches(thenLines: thenLines, elseLines: elseLines)
                }
                nestedDepth -= 1
            } else if line == "else", nestedDepth == 0 {
                inElse = true
            } else if inElse {
                elseLines.append(line)
            } else {
                thenLines.append(line)
            }
        }
        return nil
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
