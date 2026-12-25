import Foundation

/// Messages between the agent and the settings window.
public enum IPC: String {
    case queryStatus, status, startRecording, stopRecording, recorded
    case askAccessibility, askScreenRecording, relaunch, quit, showDemo, checkForUpdates

    private var name: Notification.Name { .init("dev.flit.switcher.\(rawValue)") }

    public func post(_ info: [String: String] = [:]) {
        DistributedNotificationCenter.default().postNotificationName(name, object: nil, userInfo: info, deliverImmediately: true)
    }

    public func observe(_ handler: @escaping ([String: String]) -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) {
            handler($0.userInfo as? [String: String] ?? [:])
        }
    }
}
