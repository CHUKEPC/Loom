import Foundation
import LoomCore
import LoomTools
import XCTest

final class CommandFindTests: XCTestCase {
    func testSharedHostScanRetainsPackageAndHostReferencesInOrder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-find-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        func write(_ source: String, to path: String) throws {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try source.write(to: url, atomically: true, encoding: .utf8)
        }
        let package = "packages/Sample/Sources/Sample"
        let source = "import sample\nText(l10n(\"Sample.Title\"))"
        try write(source, to: "\(package)/Loom/alpha.loom")
        try write(source, to: "\(package)/Loom/beta.loom")
        try write(#"let id = "alpha"; bridge.implement("sample.load")"#, to: "\(package)/Local.swift")
        try write(#"let ids = ["alpha", "beta"]"#, to: "App/A.swift")
        try write(#"let id = "beta""#, to: "App/B.swift")
        try write(#"let function = "sample.load""#, to: "App/SampleLoomLibrary.swift")
        try Data([0xFF]).write(to: root.appendingPathComponent("App/Unreadable.swift"))
        let strings = try PropertyListSerialization.data(fromPropertyList: ["Sample.Title": "Shared heading"], format: .xml, options: 0)
        try strings.write(to: root.appendingPathComponent("Strings.plist"))

        let previous = LoomHostProfile.current
        defer { LoomHostProfile.current = previous }
        LoomHostProfile.current = previous.with(tooling: LoomHostTooling(stringsPath: "Strings.plist", hostSourceDirectories: ["App", "\(package)"]))
        let command = LoomDeveloperCommand(currentDirectory: root)
        let output = command.run(["find", "Shared heading", "--repo", root.path, "--json"])
        XCTAssertTrue(output.ok, output.message)
        let matches = try XCTUnwrap(output.payload["matches"] as? [[String: Any]])
        let screens = try XCTUnwrap(matches.first?["screens"] as? [[String: Any]])
        XCTAssertEqual(screens.compactMap { $0["id"] as? String }, ["alpha", "beta"])
        func fileNames(_ paths: Any?) -> [String]? {
            (paths as? [String])?.map { ($0 as NSString).lastPathComponent }
        }
        XCTAssertEqual(screens.compactMap { fileNames($0["hosts"]) }, [
            ["Local.swift", "A.swift", "Local.swift"],
            ["A.swift", "B.swift"],
        ])
        for screen in screens {
            XCTAssertEqual(fileNames(screen["libraries"]), ["Local.swift", "SampleLoomLibrary.swift", "Local.swift"])
            XCTAssertEqual(screen["imports"] as? [String], ["sample"])
        }
        XCTAssertFalse(command.run(["find", "Unmatched title", "--repo", root.path]).ok)
    }
}
