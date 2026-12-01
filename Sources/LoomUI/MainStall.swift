import AppKit

enum LoomMainStall {
    static let installed: Bool = {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        guard let ms = Double(env["TG_DEBUG_MAIN_STALL_MS"] ?? ""), ms > 0 else { return false }
        let every = Double(env["TG_DEBUG_MAIN_STALL_EVERY_MS"] ?? "").map { max(ms + 50, $0) / 1000 } ?? 2
        DispatchQueue.main.async {
            let timer = Timer(timeInterval: every, repeats: true) { _ in
                usleep(useconds_t(ms * 1000))
            }
            RunLoop.main.add(timer, forMode: .common)
        }
        return true
        #else
        return false
        #endif
    }()
}
