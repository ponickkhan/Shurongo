import SwiftUI
import UserNotifications

enum TunnelAlertMode:String,CaseIterable {
    case off = "Off"
    case issues = "Needs attention"
    case all = "All changes"

    // Never interpolate a tunnel name, SSH diagnostic, host or port on the lock screen.
    func message(for event:TunnelEvent) -> String? {
        guard self != .off else { return nil }
        switch event {
        case .attention(let issue): return issue.rawValue
        case .connected: return self == .all ? "SSH tunnel connected." : nil
        case .interrupted: return self == .all ? "Connection lost. Shurongo will try to reconnect." : nil
        case .restored: return self == .all ? "SSH tunnel reconnected." : nil
        case .stopped: return self == .all ? "SSH tunnel stopped." : nil
        }
    }
}

@MainActor final class TunnelAlerts:NSObject,ObservableObject,UNUserNotificationCenterDelegate {
    static let shared = TunnelAlerts()
    private static let key = "tunnels.notifications"
    private static let prefix = "shurongo.tunnel."
    @Published private(set) var mode = TunnelAlertMode(rawValue:UserDefaults.standard.string(forKey:key) ?? "") ?? .off
    @Published private(set) var requesting = false
    @Published private(set) var warning = ""
    private var center:UNUserNotificationCenter?
    private var open:((UUID)->Void)?

    func install(open:@escaping (UUID)->Void) {
        self.open = open
        let service = UNUserNotificationCenter.current()
        service.delegate = self
        center = service
        checkPermission()
    }

    func checkPermission() {
        guard mode != .off,let center else { return }
        Task {
            let settings = await center.notificationSettings()
            guard mode != .off else { return }
            warning = settings.authorizationStatus == .denied ? denied : ""
        }
    }
    private let denied = "Allow Shurongo in System Settings → Notifications."
    func select(_ next:TunnelAlertMode) {
        guard !requesting,let center else { return }
        warning = ""
        if next == .off {
            save(.off)
            return
        }
        requesting = true
        Task {
            defer { requesting = false }
            do {
                guard try await center.requestAuthorization(options:[.alert]) else {
                    save(.off)
                    warning = denied
                    return
                }
                save(next)
            } catch { warning = "Couldn’t enable notifications. Check System Settings → Notifications." }
        }
    }
    private func save(_ next:TunnelAlertMode) {
        mode = next
        UserDefaults.standard.set(next.rawValue,forKey:Self.key)
        if next == .off,let center {
            Task {
                let notices = await center.deliveredNotifications()
                guard mode == .off else { return }
                center.removeDeliveredNotifications(withIdentifiers:notices.map(\.request.identifier).filter { $0.hasPrefix(Self.prefix) })
            }
        }
    }
    func post(_ id:UUID,_ event:TunnelEvent) {
        guard mode != .off,let center else { return }
        let identifier = Self.prefix + id.uuidString
        // Reuse one notification per tunnel and retire a resolved warning.
        center.removeDeliveredNotifications(withIdentifiers:[identifier])
        guard let body = mode.message(for:event) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Port forwarding"
        content.body = body
        let request = UNNotificationRequest(identifier:identifier,content:content,trigger:nil)
        center.add(request) { [weak self] error in
            if error != nil { Task { @MainActor in self?.warning = "Couldn’t deliver alerts. Check System Settings → Notifications." } }
        }
    }
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,
                                            withCompletionHandler complete:@escaping (UNNotificationPresentationOptions)->Void) {
        complete([.banner,.list])
    }
    nonisolated func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,
                                            withCompletionHandler complete:@escaping ()->Void) {
        let key = response.notification.request.identifier
        let clicked = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        Task { @MainActor in
            defer { complete() }
            #if OLONGHON_WORKSPACE
            if clicked,key.hasPrefix("shurongo.security.") { SecurityWatch.open(key); return }
            #endif
            guard clicked,key.hasPrefix(Self.prefix),let id = UUID(uuidString:String(key.dropFirst(Self.prefix.count))) else { return }
            self.open?(id)
        }
    }
}

struct TunnelAlertMenu:View {
    @ObservedObject private var alerts = TunnelAlerts.shared
    var body:some View {
        Menu {
            Section("Tunnel notifications") {
                ForEach(TunnelAlertMode.allCases,id:\.self) { option in
                    Button { alerts.select(option) } label: {
                        if alerts.mode == option { Label(option.rawValue,systemImage:"checkmark") }
                        else { Text(option.rawValue) }
                    }
                }
            }
            if !alerts.warning.isEmpty {
                Divider()
                Text(alerts.warning)
            }
        } label: {
            Image(systemName:!alerts.warning.isEmpty ? "bell.badge" : alerts.mode == .off ? "bell.slash" : "bell")
                .frame(width:28,height:28).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .disabled(alerts.requesting).foregroundStyle(alerts.warning.isEmpty ? Ink.symbol : Ink.warning)
            .accessibilityLabel("Tunnel notifications").accessibilityValue(alerts.mode.rawValue)
            .help(alerts.warning.isEmpty ? "Tunnel notifications · "+alerts.mode.rawValue : alerts.warning)
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in alerts.checkPermission() }
    }
}
