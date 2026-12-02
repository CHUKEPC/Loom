import LoomCore
import XCTest
@testable import LoomCompiler

final class LibraryBrowserEntryTests: XCTestCase {
    func testLibraryEntriesFollowTrustAndCurrentLibraryMetadata() {
        let source = "import sample\nText(\"Example\")"
        let visible = LoomFunction("group.publicCall", ["label"], returnType: "string", summary: "Public entry")
        let hidden = LoomFunction("group.appCall", access: .app, summary: "Application entry")
        let original = LoomLibrary(name: "sample", summary: "Sample library", functions: [visible, hidden])
        let direct = LoomFunction("next", summary: "New direct entry")
        let replacement = LoomLibrary(name: "sample", summary: "Sample library", functions: [direct])
        var data = LoomCompletionData(libraries: [original], trust: .app)
        LoomCompletionIndex.beginSession()
        defer { LoomCompletionIndex.endSession() }

        let appSections = LoomCompletion.browserSections(source: source, data: data, filter: .libraries)
        XCTAssertEqual(appSections.map(\.items).flatMap { $0 }, original.functions.map { LoomDocCatalog.entry(for: $0, library: original) })
        XCTAssertEqual(appSections.first?.title, "sample · group")
        XCTAssertEqual(appSections.first?.imported, true)

        data.trust = .user
        let userSections = LoomCompletion.browserSections(source: source, data: data, query: " PUBLIC ENTRY ", filter: .libraries)
        XCTAssertEqual(userSections.flatMap(\.items).map(\.qualifiedName), ["sample.group.publicCall"])
        XCTAssertTrue(LoomCompletion.browserSections(source: source, data: data, query: "application entry", filter: .libraries).isEmpty)

        data.libraries = [replacement]
        let updatedSections = LoomCompletion.browserSections(source: source, data: data, filter: .libraries)
        XCTAssertEqual(updatedSections.flatMap(\.items), replacement.functions.map { LoomDocCatalog.entry(for: $0, library: replacement) })
        XCTAssertEqual(updatedSections.first?.title, "sample")
    }
}
