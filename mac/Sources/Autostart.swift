import ServiceManagement

/// Opening at login, through the system's own list in System Settings > General > Login Items.
enum Autostart {
    enum State { case off, on, needsApproval }

    static var state: State {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval        // switched off by the user in System Settings
        default: return .off
        }
    }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }

    static func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
