import Foundation
import LoomTools
import XCTest

final class CommandShotAllTests: XCTestCase {
    func testBatchImagesMatchIndependentScenarioRenders() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-shot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }

        let source = #"""
        state title = "Before"
        VStack {
            Text(title)
            Button("Change") { title = "After" }.id("change")
        }
        """#
        let fixture = """
        {
          "width": 240,
          "height": 160,
          "scenarios": {
            "changed": {"actions": [{"tap": "change"}]},
            "darkOnly": {"theme": "dark", "state": {"title": "Explicit theme"}}
          }
        }
        """
        try source.write(to: folder.appendingPathComponent("fixture.loom"), atomically: true, encoding: .utf8)
        try fixture.write(to: folder.appendingPathComponent("fixture.mock.json"), atomically: true, encoding: .utf8)

        let command = LoomDeveloperCommand(currentDirectory: folder)
        let batch = command.run(["shot", "fixture.loom", "--all", "batch", "--trust", "user"])
        XCTAssertTrue(batch.ok, batch.message)
        let scenarios = [("default", false), ("default", true), ("changed", false), ("changed", true), ("darkOnly", false)]
        let paths = try XCTUnwrap(batch.payload["png"] as? [String])
        XCTAssertEqual(paths.map { URL(fileURLWithPath: $0).lastPathComponent }, scenarios.map { name, dark in
            "fixture-\(name)\(dark ? "-dark" : "").png"
        })
        for ((name, dark), path) in zip(scenarios, paths) {
            var arguments = ["shot", "fixture.loom", "single.png", "--scenario", name, "--trust", "user"]
            if dark { arguments.append("--dark") }
            let single = command.run(arguments)
            XCTAssertTrue(single.ok, single.message)
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)),
                           try Data(contentsOf: folder.appendingPathComponent("single.png")))
        }
    }
}
