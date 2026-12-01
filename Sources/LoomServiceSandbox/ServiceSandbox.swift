import Foundation
import Security

public enum LoomServiceSandbox {
    public static let isActive: Bool = {
        guard let task = SecTaskCreateFromSelf(nil),
              SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) as? Bool == true,
              let id = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"], !id.isEmpty,
              let user = getpwuid(getuid()), let home = user.pointee.pw_dir else { return false }
        guard let directory = opendir(home) else { return errno == EACCES || errno == EPERM }
        closedir(directory)
        return false
    }()
}
