import Darwin

public enum LoomBenchCounters {
    public static func footprintKB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1024 : 0
    }

    private typealias SelfCounts = @convention(c) (Int32, UnsafeMutableRawPointer, Int) -> Int32
    private static let selfCounts: SelfCounts? = dlopen(nil, RTLD_NOW).flatMap { dlsym($0, "thread_selfcounts") }.map { unsafeBitCast($0, to: SelfCounts.self) }

    public static func counters() -> (instructions: UInt64, cycles: UInt64)? {
        guard let f = selfCounts else { return nil }
        var buf: (UInt64, UInt64) = (0, 0)
        let r = withUnsafeMutableBytes(of: &buf) { f(1, $0.baseAddress!, 16) }
        return r == 0 ? (buf.0, buf.1) : nil
    }
}
