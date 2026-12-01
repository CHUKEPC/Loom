import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools

final class OverrideSigningTests: XCTestCase {
    let bundledSource = "state on = false\nVStack { Text(\"bundled\"); Toggle(value: on) }"
    let overrideSource = "state on = true\nHStack { Text(\"mine\"); Toggle(value: on) }"
    var fetches = 0
    var key: Data? = Data((0..<32).map { UInt8($0 &* 7 &+ 3) })

    override func setUp() {
        super.setUp()
        LoomCompilation.useInProcessCompiler()
        fetches = 0
    }

    func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-signing-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func signer() -> LoomOverrideSigner {
        LoomOverrideSigner { [unowned self] in
            self.fetches += 1
            return self.key
        }
    }

    func bundled() throws -> Document { try LoomCompiler.compile(bundledSource) }

    func testMacBindsNameAndBytes() {
        let s = signer()
        let data = Data(overrideSource.utf8)
        let sig = LoomOverrideSigner.encode(s.signature(fileName: "a.loom", data: data)!)
        XCTAssertEqual(s.verify(fileName: "a.loom", data: data, sidecar: sig), .signed)
        XCTAssertEqual(s.verify(fileName: "b.loom", data: data, sidecar: sig), .mismatch)
        XCTAssertEqual(s.verify(fileName: "a.loomb", data: data, sidecar: sig), .mismatch)
        XCTAssertEqual(s.verify(fileName: "a.loom", data: data + Data([32]), sidecar: sig), .mismatch)
        XCTAssertEqual(s.verify(fileName: "a.loom", data: data, sidecar: Data("zz".utf8)), .mismatch)
        XCTAssertEqual(fetches, 1)
        key = nil
        XCTAssertEqual(signer().verify(fileName: "a.loom", data: data, sidecar: sig), .noKey)
    }

    func testShortKeyIsNoKey() {
        key = Data(repeating: 1, count: 16)
        XCTAssertNil(signer().signature(fileName: "a.loom", data: Data()))
    }

    func testLockedAndSensitiveScreensKeepTheBundledScreen() throws {
        let dir = tempDir()
        var resolver = LoomScreenResolver(directory: dir, prelude: nil, signer: signer(), requireSignatures: true)
        try resolver.writeOverride(id: "auth.phone", source: overrideSource)
        try resolver.writeOverride(id: "settings.main", source: overrideSource)
        LoomScreenResolver.lockedScreen = { $0.hasPrefix("auth.") }
        defer { LoomScreenResolver.lockedScreen = nil }
        XCTAssertNil(resolver.overrideURL(id: "auth.phone"))
        XCTAssertEqual(resolver.resolve(id: "auth.phone", bundled: try bundled()).1, .bundled)
        XCTAssertThrowsError(try resolver.writeOverride(id: "auth.code", source: overrideSource))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("auth.code.loom").path))
        guard case .override = resolver.resolve(id: "settings.main", bundled: try bundled()).1 else { return XCTFail("an unlocked screen keeps its override") }
        let sensitive = try LoomCompiler.compile("meta sensitive = true\n" + bundledSource)
        XCTAssertEqual(resolver.resolve(id: "settings.main", bundled: sensitive).1, .bundled)
        resolver.overrideTrust = .app
        XCTAssertNotNil(resolver.overrideURL(id: "auth.phone"))
    }

    func testStrictResolverAcceptsOnlyItsOwnSignatures() throws {
        let dir = tempDir()
        let resolver = LoomScreenResolver(directory: dir, prelude: nil, signer: signer(), requireSignatures: true)
        let url = dir.appendingPathComponent("a.loom")
        try overrideSource.write(to: url, atomically: true, encoding: .utf8)
        guard case let .rejectedOverride(_, why) = resolver.resolve(id: "a", bundled: try bundled()).1 else { return XCTFail("unsigned file was accepted") }
        XCTAssertEqual(why, "not signed")

        try resolver.writeOverride(id: "a", source: overrideSource)
        XCTAssertEqual(resolver.resolve(id: "a", bundled: try bundled()).1, .override(url))
        XCTAssertEqual(resolver.signature(of: url), .signed)

        try (overrideSource + "\n").write(to: url, atomically: true, encoding: .utf8)
        guard case let .rejectedOverride(_, tampered) = resolver.resolve(id: "a", bundled: try bundled()).1 else { return XCTFail("tampered file was accepted") }
        XCTAssertEqual(tampered, "signature does not match")

        try resolver.writeOverride(id: "a", source: overrideSource)
        try FileManager.default.copyItem(at: url, to: dir.appendingPathComponent("b.loom"))
        try FileManager.default.copyItem(at: LoomScreenResolver.signatureURL(url), to: dir.appendingPathComponent("b.loom.sig"))
        guard case .rejectedOverride = resolver.resolve(id: "b", bundled: try bundled()).1 else { return XCTFail("a signature moved to another screen was accepted") }

        try resolver.removeOverride(id: "a")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: LoomScreenResolver.signatureURL(url).path))
        XCTAssertEqual(resolver.resolve(id: "a", bundled: try bundled()).1, .bundled)
    }

    func testRefusesSignedAndUnsignedBinaryOverrides() throws {
        let dir = tempDir()
        let signingKey = signer()
        let binary = try LoomCompiler.compile(overrideSource).encoded()
        let url = dir.appendingPathComponent("a.loomb")
        let strict = LoomScreenResolver(directory: dir, prelude: nil, signer: signingKey, requireSignatures: true)
        let permissive = LoomScreenResolver(directory: dir, prelude: nil)
        XCTAssertThrowsError(try strict.writeOverride(id: "a", binary: binary))
        try binary.write(to: url)
        let signature = try XCTUnwrap(signingKey.signature(fileName: url.lastPathComponent, data: binary))
        try LoomOverrideSigner.encode(signature).write(to: LoomScreenResolver.signatureURL(url))
        for resolver in [strict, permissive] {
            let (document, origin) = resolver.resolve(id: "a", bundled: try bundled())
            XCTAssertEqual(document, try bundled())
            XCTAssertEqual(origin, .rejectedOverride(url, "only .loom source files are accepted"))
        }
    }

    func testChatAttachmentCannotInheritBundledTrust() throws {
        let dir = tempDir()
        let url = dir.appendingPathComponent("a.loom")
        try bundledSource.write(to: url, atomically: true, encoding: .utf8)
        let config = LoomEditorConfiguration.chatFile(name: "a.loom", source: overrideSource, bundledScreens: ["a": url],
            resolver: LoomScreenResolver(directory: dir, prelude: nil),
            context: LoomUIContext(theme: .light, localize: { $0 }), completion: .init())
        XCTAssertEqual(config.trust, .untrusted)
        XCTAssertNil(config.save)
        XCTAssertNil(config.moduleResolver)
    }

    func testStrictComponentsNeedASignature() throws {
        let dir = tempDir()
        let resolver = LoomScreenResolver(directory: dir, prelude: "component Base() { Text(\"base\") }", signer: signer(), requireSignatures: true)
        let components = "component Badge(n) { Text(\"#\\(n)\") }"
        try components.write(to: resolver.componentsURL!, atomically: true, encoding: .utf8)
        XCTAssertFalse(resolver.effectivePrelude!.contains("Badge"))
        try resolver.writeComponents(components)
        XCTAssertTrue(resolver.effectivePrelude!.contains("Badge"))
        XCTAssertTrue(resolver.effectivePrelude!.contains("Base"))
    }

    func testStrictWithoutKeyRejectsAndWritesNothing() throws {
        key = nil
        let dir = tempDir()
        let resolver = LoomScreenResolver(directory: dir, prelude: nil, signer: signer(), requireSignatures: true)
        XCTAssertThrowsError(try resolver.writeOverride(id: "a", source: overrideSource))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("a.loom").path))
        try overrideSource.write(to: dir.appendingPathComponent("a.loom"), atomically: true, encoding: .utf8)
        try LoomOverrideSigner.encode(Data(repeating: 0, count: 32)).write(to: dir.appendingPathComponent("a.loom.sig"))
        guard case let .rejectedOverride(_, why) = resolver.resolve(id: "a", bundled: try bundled()).1 else { return XCTFail() }
        XCTAssertEqual(why, "no signing key")
    }

    func testLenientResolverAcceptsUnsignedAndNeverFetchesTheKeyForThem() throws {
        let dir = tempDir()
        let resolver = LoomScreenResolver(directory: dir, prelude: nil, signer: signer(), requireSignatures: false)
        XCTAssertEqual(resolver.resolve(id: "a", bundled: try bundled()).1, .bundled)
        try overrideSource.write(to: dir.appendingPathComponent("a.loom"), atomically: true, encoding: .utf8)
        XCTAssertEqual(resolver.resolve(id: "a", bundled: try bundled()).1, .override(dir.appendingPathComponent("a.loom")))
        XCTAssertEqual(resolver.signature(of: dir.appendingPathComponent("a.loom")), .unsigned)
        XCTAssertEqual(fetches, 0)
        try resolver.writeOverride(id: "a", source: overrideSource)
        XCTAssertEqual(resolver.signature(of: dir.appendingPathComponent("a.loom")), .signed)
        try (overrideSource + "\n").write(to: dir.appendingPathComponent("a.loom"), atomically: true, encoding: .utf8)
        XCTAssertEqual(resolver.signature(of: dir.appendingPathComponent("a.loom")), .mismatch)
        XCTAssertEqual(resolver.resolve(id: "a", bundled: try bundled()).1, .override(dir.appendingPathComponent("a.loom")))
    }

    func testUnsignedWriterDropsAStaleSignature() throws {
        let dir = tempDir()
        let signed = LoomScreenResolver(directory: dir, prelude: nil, signer: signer())
        try signed.writeOverride(id: "a", source: overrideSource)
        let sidecar = dir.appendingPathComponent("a.loom.sig")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sidecar.path))
        try LoomScreenResolver(directory: dir, prelude: nil).writeOverride(id: "a", source: overrideSource + "\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecar.path))
    }

    func testAgentToolsSignTheirWrites() throws {
        let root = tempDir()
        let bundledURL = root.appendingPathComponent("demo.screen.loom")
        try bundledSource.write(to: bundledURL, atomically: true, encoding: .utf8)
        let host = LoomDirectoryHost(bundled: { ["demo.screen": bundledURL] }, overrides: root.appendingPathComponent("overrides"), renderDirectory: root.appendingPathComponent("renders"), prelude: nil, context: { LoomUIContext(theme: .light, localize: { $0 }) }, signer: signer(), requireSignatures: true)
        let tools = LoomAgentTools(host: host)
        XCTAssertEqual(tools.call("loom_write_screen", ["id": "demo.screen", "source": overrideSource])["installed"] as? Bool, true)
        let url = root.appendingPathComponent("overrides/demo.screen.loom")
        XCTAssertEqual(host.resolver.signature(of: url), .signed)
        XCTAssertEqual(host.resolver.resolve(id: "demo.screen", bundled: try bundled()).1, .override(url))
        XCTAssertEqual(tools.call("loom_write_components", ["source": "component Badge(n) { Text(\"#\\(n)\") }"])["written"] as? [String], ["Badge"])
        XCTAssertEqual(host.resolver.signature(of: host.resolver.componentsURL!), .signed)
        _ = tools.call("loom_revert_screen", ["id": "demo.screen"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path + ".sig"))
    }
}
