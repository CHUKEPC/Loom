import XCTest
import LoomCore
@testable import LoomCompiler

final class CompilerDocAndSyntaxTests: XCTestCase {
    func testDocCatalogCategoriesForViewsModifiersAndStdlib() {
        let views = Dictionary(uniqueKeysWithValues: LoomDocCatalog.viewEntries.map { ($0.name, $0) })
        XCTAssertEqual(views["VStack"]?.category, "Views · Layout")
        XCTAssertEqual(views["Text"]?.category, "Views · Text")
        XCTAssertTrue(LoomDocCatalog.viewEntries.allSatisfy {
            $0.category == "Views" || $0.category.hasPrefix("Views · ")
        })

        let modifiers = Dictionary(uniqueKeysWithValues: LoomDocCatalog.modifierEntries.map { ($0.name, $0) })
        XCTAssertEqual(modifiers["padding"]?.category, "Modifiers · Layout")
        XCTAssertEqual(modifiers["font"]?.category, "Modifiers · Text")
        XCTAssertTrue(LoomDocCatalog.modifierEntries.allSatisfy {
            $0.category == "Modifiers" || $0.category.hasPrefix("Modifiers · ")
        })

        let stdlib = Dictionary(uniqueKeysWithValues: LoomDocCatalog.stdlibEntries.map { ($0.name, $0) })
        XCTAssertEqual(stdlib["count"]?.category, "Standard Library · Collections")
        XCTAssertEqual(stdlib["str"]?.category, "Standard Library · Strings")
        XCTAssertTrue(LoomDocCatalog.stdlibEntries.allSatisfy {
            $0.category == "Standard Library" || $0.category.hasPrefix("Standard Library · ")
        })
    }

    func testFixtureExpressionDescribeAndFailureFormatting() throws {
        XCTAssertEqual(LoomFixtureExpression.describe(.null), "nil")
        XCTAssertEqual(LoomFixtureExpression.describe(.string("hi")), "\"hi\"")
        XCTAssertEqual(LoomFixtureExpression.describe(.int(42)), "42")
        XCTAssertEqual(LoomFixtureExpression.describe(.bool(true)), "true")

        let longList = Value.list((0..<10).map { .int($0) })
        XCTAssertEqual(LoomFixtureExpression.describe(longList), "[0, 1, 2, 3, 4, 5, 6, 7, … 10 items]")

        let record = Value.record([
            "z": .int(26),
            "b": .string("beta"),
            "a": .int(1),
            "c": .null,
            "d": .bool(false),
            "e": .int(5),
            "f": .int(6),
            "g": .int(7),
            "h": .int(8),
        ])
        XCTAssertEqual(
            LoomFixtureExpression.describe(record),
            "[a: 1, b: \"beta\", c: nil, d: false, e: 5, f: 6, g: 7, h: 8]"
        )

        let blocks = try LoomFixtureBlock.parse("""
        test "check" {
            expect(meta == ["a": 1])
        }
        """, keyword: "test")
        XCTAssertEqual(blocks.count, 1)
        let expr = blocks[0].steps[0].arguments[0].expression
        let message = try expr.failure { name, args in
            XCTAssertEqual(name, "state")
            XCTAssertEqual(args, [.string("meta")])
            return .record(["b": .int(2), "a": .int(1)])
        }
        XCTAssertEqual(message, "meta == [\"a\": 1]: meta is [a: 1, b: 2] and [\"a\": 1] is [a: 1]")
    }

    func testShaderValueDiagnosticsAndValidCompilation() throws {
        let validSource = """
        shader tint \"\"\"
        LOOM_COLOR_EFFECT(tint) {
            return half4(loom_color(u.args[0]));
        }
        \"\"\"
        VStack {
            Text("hi").colorEffect("tint", "#ff0000")
        }
        """
        _ = try LoomCompiler.compile(validSource, trust: .app)

        let unknownArgSource = """
        shader tint \"\"\"
        LOOM_COLOR_EFFECT(tint) {
            return half4(1, 0, 0, 1);
        }
        \"\"\"
        VStack {
            Text("hi").colorEffect("tint", bogus: 1)
        }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(unknownArgSource, trust: .app)) { error in
            XCTAssertTrue("\(error)".contains("unknown shader argument bogus"), "\(error)")
        }

        let wrongKindSource = """
        shader fillOnly \"\"\"
        LOOM_FILL(fillOnly) {
            return half4(1, 0, 0, 1);
        }
        \"\"\"
        VStack {
            Text("hi").shader("fillOnly")
        }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(wrongKindSource, trust: .app)) { error in
            XCTAssertTrue("\(error)".contains("is a LOOM_FILL shader"), "\(error)")
        }
    }

    func testGameCodegenAtlasSpanAndUnknownArgumentDiagnostics() throws {
        let validSource = """
        pixels heroArt(
            palette: ["x": "#ff0000"],
            size: [14, 10],
            data: \"\"\"
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            xxxxxxxxxxxxxx
            \"\"\"
        )
        spritesheet hero(
            image: "heroArt",
            frame: [4, 4],
            margin: 1,
            spacing: 2,
            clips: ["idle": ["frames": [0], "fps": 8]]
        )
        tilemap level(
            tileset: "heroArt",
            tile: [4, 2],
            margin: 1,
            spacing: 2,
            legend: ["#": 0],
            data: \"\"\"
            ##
            \"\"\"
        )
        VStack {
            Sprite("hero", clip: "idle")
            Tilemap("level")
        }
        """
        let doc = try LoomCompiler.compile(validSource)
        let gameProps = doc.nodes.flatMap(\.props).filter { $0.key == .game }
        XCTAssertEqual(gameProps.count, 2)
        if case let .constant(.record(sprite)) = gameProps[0].value,
           case let .record(sheet)? = sprite["sheet"] {
            XCTAssertEqual(sheet["cols"]?.asInt, 2)
        } else {
            XCTFail("expected constant sprite game prop")
        }
        if case let .constant(.record(tilemap)) = gameProps[1].value,
           case let .record(map)? = tilemap["map"],
           let tilesets = map["tilesets"]?.asList,
           case let .record(ts)? = tilesets.first {
            XCTAssertEqual(ts["cols"]?.asInt, 2)
            XCTAssertEqual(ts["count"]?.asInt, 4)
        } else {
            XCTFail("expected constant tilemap game prop")
        }

        let badCamera = """
        Physics(camera: .follow("hero", bogus: 1)) {
            Text("a")
        }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(badCamera)) { error in
            XCTAssertTrue("\(error)".contains("unknown camera argument bogus"), "\(error)")
        }

        let badClip = """
        spritesheet hero(
            image: "atlas.png",
            frame: 8,
            columns: 2,
            clips: ["idle": ["frames": [0], "bogus": 1]]
        )
        VStack { Sprite("hero") }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(badClip)) { error in
            XCTAssertTrue("\(error)".contains("unknown clip argument bogus"), "\(error)")
        }

        let badTilemap = """
        tilemap level(
            tileset: "atlas.png",
            columns: 2,
            legend: ["#": 0],
            bogus: 1,
            data: "#"
        )
        VStack { Tilemap("level") }
        """
        XCTAssertThrowsError(try LoomCompiler.compile(badTilemap)) { error in
            XCTAssertTrue("\(error)".contains("unknown tilemap argument bogus"), "\(error)")
        }
    }
}
