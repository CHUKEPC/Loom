import XCTest
import LoomCompiler
import LoomCore

final class AudioCompilerTests: XCTestCase {
    func record(_ doc: Document, _ key: PropKey) -> Bool {
        doc.nodes.contains { $0.props.contains { $0.key == key } }
    }

    func testSoundAndAudioModifiersCompile() throws {
        let doc = try LoomCompiler.compile("""
        state hits = 0
        VStack {
            Text("a").sound("builtin:coin", trigger: hits, volume: 0.5, pitch: 1.2, pan: -0.5, voices: 2, spatial: false, range: 300, fade: 0.1)
            Text("b").sound("builtin:engine", loop: true, playing: hits > 0)
        }.audio(music: "builtin:music1", musicVolume: 0.6, loopMusic: true, crossfade: 2, volume: 0.9, effectsVolume: 0.8, paused: false, listener: "hero", range: 500, rolloff: 1.5, spatial: .hrtf, voices: 12)
        """)
        XCTAssertTrue(record(doc, .sound))
        XCTAssertTrue(record(doc, .audio))
        XCTAssertFalse(PropKey.sound.affectsLayout)
        XCTAssertFalse(PropKey.audio.affectsLayout)
    }

    func testSoundOn3DNodesStaysASeparateProp() throws {
        let doc = try LoomCompiler.compile("""
        Scene3D(camera: .perspective(fov: 50, position: [0, 4, 8], target: [0, 0, 0])) {
            Mesh(.box).position([1, 0, 0]).sound("builtin:hum", loop: true).id("box")
        }.frame(height: 200)
        """)
        let node = try XCTUnwrap(doc.nodes.first { n in n.props.contains { $0.key == .node3d } })
        XCTAssertTrue(node.props.contains { $0.key == .sound })
    }

    func testModifierErrors() {
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"x\").sound(loop: true)"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"x\").sound(\"a\", bogus: 1)"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"x\").sound(\"a\", loop: true, loop: false)"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"x\").audio(\"music\")"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"x\").audio(spatial: .stereo)"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"x\").audio(music: \"a\", nope: 1)"))
        XCTAssertThrowsError(try LoomCompiler.compile("Text(\"x\").sound(\"a\") { }"))
    }

    func testLibraryIsDeclaredForAllTrustsAndTypeChecked() throws {
        let names = LoomStandardLibrary.audio.functions.map(\.name)
        for n in ["audio.play", "audio.playAt", "audio.playOn", "audio.start", "audio.stop", "audio.set", "audio.music", "audio.stopMusic", "audio.volume", "audio.pause", "audio.resume", "audio.stopAll", "audio.preload", "audio.duration", "audio.playing", "audio.voices"] {
            XCTAssertTrue(names.contains(n), n)
        }
        XCTAssertTrue(LoomStandardLibrary.audio.functions.allSatisfy { $0.access == .public && $0.permission == "audio" })
        XCTAssertNoThrow(try LoomCompiler.compile("import audio\non key(code) { audio.play(\"builtin:coin\", 0.5) }\nText(\"x\")", trust: .untrusted))
        XCTAssertThrowsError(try LoomCompiler.compile("import audio\non key(code) { audio.play() }\nText(\"x\")"))
        XCTAssertThrowsError(try LoomCompiler.compile("import audio\non key(code) { audio.nothing() }\nText(\"x\")"))
    }

    func testEditorSignaturesAndCompletion() {
        let modifiers = LoomDocCatalog.modifierEntries.map(\.name)
        XCTAssertTrue(modifiers.contains("sound"))
        XCTAssertTrue(modifiers.contains("audio"))
        let sound = LoomDocCatalog.modifierEntries.first { $0.name == "sound" }
        XCTAssertTrue(sound?.signature.contains("trigger?") ?? false)
        XCTAssertTrue(LoomSyntax.modifiers.contains("sound"))
        let source = "import audio\non key(code) { audio.pl"
        let items = LoomCompletion.complete(source, cursor: source.utf16.count, data: LoomCompletionData()).items.map(\.label)
        XCTAssertTrue(items.contains { $0.hasPrefix("play") }, "\(items)")
        let modSource = "Text(\"x\").sou"
        let modItems = LoomCompletion.complete(modSource, cursor: modSource.utf16.count, data: LoomCompletionData()).items.map(\.label)
        XCTAssertTrue(modItems.contains { $0.hasPrefix("sound") }, "\(modItems)")
    }
}
