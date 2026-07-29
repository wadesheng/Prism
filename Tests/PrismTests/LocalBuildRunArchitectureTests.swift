import Foundation
import Testing

@Suite("Local macOS build and run architecture")
struct LocalBuildRunArchitectureTests {
    @Test("Debug and release launch paths cannot leave two Prism bundles")
    func singleLaunchBundleWithIcon() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let script = try String(
            contentsOf: root.appending(path: "script/build_and_run.sh"),
            encoding: .utf8
        )
        let bootstrap = try String(
            contentsOf: root.appending(
                path: "Sources/Prism/App/AppBootstrap.swift"
            ),
            encoding: .utf8
        )

        #expect(script.contains("RELEASE_APP_BUNDLE=\"$DIST_DIR/release/$APP_NAME.app\""))
        #expect(script.contains("ICON=\"$ROOT_DIR/Distribution/Prism.icns\""))
        #expect(script.contains("APP_RESOURCES=\"$APP_CONTENTS/Resources\""))
        #expect(script.contains("rm -rf \"$APP_BUNDLE\"\n  \"$ROOT_DIR/script/package_release.sh\" --local"))
        #expect(script.contains("rm -rf \"$RELEASE_APP_BUNDLE\"\n\nswift build"))
        #expect(script.contains("<key>CFBundleIconFile</key>\n  <string>Prism.icns</string>"))
        #expect(script.contains(
            "<key>NSAppTransportSecurity</key>\n"
                + "  <dict>\n"
                + "    <key>NSAllowsArbitraryLoads</key>\n"
                + "    <true/>\n"
                + "  </dict>"
        ))
        #expect(script.contains("install -m 0644 \"$ICON\" \"$APP_RESOURCES/Prism.icns\""))
        #expect(script.contains(
            "--env \"PRISM_LOAD_COMPLETE_ANALYSIS_FIXTURE=1\""
        ))
        #expect(script.contains(
            "--env \"PRISM_RELEASE_SCENARIO=$SCENARIO\""
        ))
        #expect(script.contains(
            "--scenario empty|partial|complete|stale|cloud-unavailable|monthly-review"
        ))
        #expect(bootstrap.contains(
            "DevelopmentAnalysisFixture.isEnabled\n"
                + "            ? \"Prism Analysis QA\"\n"
                + "            : \"Prism Development\""
        ))
    }
}
