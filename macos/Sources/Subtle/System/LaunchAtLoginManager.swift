import Foundation
import ServiceManagement
import Combine

@MainActor
public final class LaunchAtLoginManager: ObservableObject {
    @Published public private(set) var isEnabled: Bool = false
    @Published public private(set) var statusNote: String = ""

    public init() {
        refresh()
    }

    public func refresh() {
        switch SMAppService.mainApp.status {
        case .enabled:
            isEnabled = true
            statusNote = "已开启，开机后自动静默运行"
        case .requiresApproval:
            isEnabled = false
            statusNote = "请在「系统设置 → 通用 → 登录项」中允许 Subtle"
        case .notRegistered, .notFound:
            isEnabled = false
            statusNote = ""
        @unknown default:
            isEnabled = false
            statusNote = ""
        }
    }

    public func setEnabled(_ enable: Bool) {
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refresh()
        } catch {
            refresh()
            statusNote = "设置登录项失败（请先将 Subtle.app 拖到「应用程序」后再开启）"
        }
    }
}
