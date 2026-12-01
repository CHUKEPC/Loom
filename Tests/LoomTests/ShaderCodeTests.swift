import Foundation
import XCTest
@testable import LoomCore

final class ShaderCodeTests: XCTestCase {
    func testAnalyzeRecognizesAllShaderKindsAndWhitespace() {
        let cases: [(String, String, String)] = [
            ("tint", "LOOM_COLOR_EFFECT(tint) { return color; }", "color"),
            ("wave", "LOOM_DISTORTION_EFFECT ( wave ) { return position; }", "distortion"),
            ("blur", "LOOM_LAYER_EFFECT(\n  blur\n) { return layer.sample(position); }", "layer"),
            ("solid", "LOOM_FILL( solid_1 ) { return half4(1); }", "fill"),
        ]
        for (name, source, expectedKind) in cases {
            let shaderName = name == "solid" ? "solid_1" : name
            let info = LoomShaderCode.analyze(name: shaderName, source: source, line: 12)
            XCTAssertEqual(info, LoomShaderInfo(name: shaderName, kind: expectedKind, argCount: 0, colorArgs: [], source: source, line: 12))
        }
    }

    func testAnalyzeRequiresMatchingNameAndUsesLastMatchingDeclaration() {
        XCTAssertNil(LoomShaderCode.analyze(name: "wanted", source: "LOOM_FILL(other) { return half4(1); }", line: 1))
        XCTAssertNil(LoomShaderCode.analyze(name: "wanted", source: "half4 wanted() { return half4(1); }", line: 1))

        let multiple = """
        LOOM_FILL(other) { return half4(0); }
        LOOM_FILL(target) { return half4(1); }
        LOOM_COLOR_EFFECT(target) { return color; }
        """
        let info = LoomShaderCode.analyze(name: "target", source: multiple, line: 7)
        XCTAssertEqual(info?.kind, "color")
        XCTAssertEqual(info?.line, 7)
    }

    func testAnalyzeCountsArgumentsCapsAtEightAndSortsUniqueColorArgs() {
        let source = """
        LOOM_COLOR_EFFECT(mixTint) {
            half4 b = loom_color ( u . args [ 2 ] );
            half4 a = loom_color(u.args[0]);
            half4 dup = loom_color(u.args[2]);
            float s = loom_arg ( u , 4 , 0.5 );
            float w = u . args [ 1 ] . x;
            return mix(a, b, half(s * w));
        }
        """
        let info = LoomShaderCode.analyze(name: "mixTint", source: source, line: 3)
        XCTAssertEqual(info?.kind, "color")
        XCTAssertEqual(info?.argCount, 5)
        XCTAssertEqual(info?.colorArgs, [0, 2])

        let high = """
        LOOM_FILL(high) {
            half4 c = loom_color(u.args[9]);
            float v = loom_arg(u, 12, 1.0);
            return c * half(v);
        }
        """
        let capped = LoomShaderCode.analyze(name: "high", source: high, line: 1)
        XCTAssertEqual(capped?.argCount, 8)
        XCTAssertEqual(capped?.colorArgs, [9])
    }

    func testShadersInMetaAndValueRoundTrip() {
        let a = LoomShaderInfo(name: "alpha", kind: "fill", argCount: 2, colorArgs: [0, 1], source: "LOOM_FILL(alpha) {}", line: 4)
        let b = LoomShaderInfo(name: "beta", kind: "color", argCount: 1, colorArgs: [], source: "LOOM_COLOR_EFFECT(beta) {}", line: 9)
        let meta: LoomRecord = [
            "shaders": .record([
                "beta": b.value,
                "invalid": .record(["source": .string("missing kind")]),
                "alpha": a.value,
            ])
        ]
        XCTAssertEqual(LoomShaderCode.shaders(in: meta), [a, b])
        XCTAssertEqual(LoomShaderCode.shaders(in: [:]), [])
        XCTAssertEqual(LoomShaderCode.shaders(in: ["shaders": .int(1)]), [])

        let minimal = LoomShaderInfo(name: "min", value: .record(["source": .string("s"), "kind": .string("fill")]))
        XCTAssertEqual(minimal, LoomShaderInfo(name: "min", kind: "fill", argCount: 0, colorArgs: [], source: "s", line: 1))
        XCTAssertNil(LoomShaderInfo(name: "bad", value: .string("not a record")))
    }

    func testProgramFormatsHeaderAndLineDirectives() {
        let s = LoomShaderInfo(name: "glow", kind: "fill", argCount: 0, colorArgs: [], source: "LOOM_FILL(glow) { return half4(1); }", line: 5)
        let program = LoomShaderCode.program([s], file: "card.loom")
        XCTAssertTrue(program.hasPrefix(LoomShaderCode.header + "\n"))
        XCTAssertTrue(program.hasSuffix("#line 5 \"card.loom\"\nLOOM_FILL(glow) { return half4(1); }\n"))
    }

    func testFirstErrorParsesDiagnosticsAndEscapesFilenames() {
        let log = """
        screen.loom:3:1: warning: unused parameter
        other.loom:4:2: error: wrong file
        screen.loom:12:7: error: use of undeclared identifier 'x'
        screen.loom:20:1: error: second error
        """
        let err = LoomShaderCode.firstError(log, file: "screen.loom")
        XCTAssertEqual(err?.line, 12)
        XCTAssertEqual(err?.column, 7)
        XCTAssertEqual(err?.message, "use of undeclared identifier 'x'")

        let specialFile = "a+b.(test)[1].loom"
        let specialErr = LoomShaderCode.firstError("prefix \(specialFile):99:4: error: boom", file: specialFile)
        XCTAssertEqual(specialErr?.line, 99)
        XCTAssertEqual(specialErr?.column, 4)
        XCTAssertEqual(specialErr?.message, "boom")

        let emptyMsg = LoomShaderCode.firstError("screen.loom:2:3: error: \nnext", file: "screen.loom")
        XCTAssertEqual(emptyMsg?.line, 2)
        XCTAssertEqual(emptyMsg?.column, 3)
        XCTAssertEqual(emptyMsg?.message, "")

        XCTAssertNil(LoomShaderCode.firstError("screen.loom:1:1: warning: only warning", file: "screen.loom"))
        XCTAssertNil(LoomShaderCode.firstError("screen.loom:x:1: error: non-numeric", file: "screen.loom"))
        XCTAssertNil(LoomShaderCode.firstError("", file: "screen.loom"))
    }
}
