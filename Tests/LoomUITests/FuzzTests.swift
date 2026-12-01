import XCTest
import LoomCompiler
import LoomCore
import LoomFuzz

final class FuzzTests: XCTestCase {
    func slice(_ target: LoomFuzz.Target, _ count: Int, seed: UInt64 = 0x10AD) {
        let completionSession = target == .compiler ? LoomCompletionSession() : nil
        defer { withExtendedLifetime(completionSession) {} }
        let start = Date()
        for i in 0..<count {
            autoreleasepool { LoomFuzz.run(target, seed: seed, iteration: i) }
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 120, "\(target.rawValue) slice is too slow")
    }

    func testDecoderSlice() { slice(.decoder, 1500) }
    func testCompilerSlice() { slice(.compiler, 1500) }
    func testVMSlice() { slice(.vm, 3000) }
    func testRuntimeSlice() { slice(.runtime, 120) }
    func testJSONSlice() { slice(.json, 500) }
    func testRegexSlice() { slice(.regex, 500) }
    func testDateSlice() { slice(.date, 500) }

    func testInputsAreDeterministic() {
        for target in LoomFuzz.Target.allCases {
            XCTAssertEqual(LoomFuzz.input(target, seed: 7, iteration: 3), LoomFuzz.input(target, seed: 7, iteration: 3))
        }
    }

    func testFoundCasesStayFixed() {
        for (target, seed, iteration) in [(LoomFuzz.Target.vm, UInt64(1), 16720), (.vm, 1, 17233), (.vm, 4269, 496), (.vm, 99, 47794), (.runtime, 2, 75), (.runtime, 2, 437), (.runtime, 2, 978), (.runtime, 7, 989)] {
            let start = Date()
            LoomFuzz.run(target, seed: seed, iteration: iteration)
            XCTAssertLessThan(Date().timeIntervalSince(start), 60, "\(target.rawValue) \(seed) \(iteration)")
        }
    }
}
