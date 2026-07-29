import Foundation
import Testing

@Suite("Sidebar navigation source shape")
struct SidebarNavigationSourceShapeTests {
    @Test(
        "Primary workspace rows use concrete tags so pointer and keyboard selection work"
    )
    func concreteWorkspaceTags()
        throws
    {
        let source = try String(
            contentsOf:
                repositoryRoot
                .appendingPathComponent(
                    "Sources/Prism/Views/SidebarView.swift"
                ),
            encoding: .utf8
        )

        #expect(
            source.contains(
                ".tag(workspace)"
            )
        )
        #expect(
            !source.contains(
                ".tag(Optional(workspace))"
            )
        )
        #expect(
            source.contains(
                "\"sidebar.workspace.\""
            )
        )
    }

    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }
}
