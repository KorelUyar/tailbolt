#if DEBUG
import AppKit
import TailboltCore

/// Dev/QA, debug builds only: `TAILBOLT_DEMO_FAILED=timeout|refused|other` shows the shelf with the example
/// tailnet and one failed send to the first Mac, so the tile's failure label can be looked at in a real
/// window. `TAILBOLT_DEMO_FAILED_POPOVER=1` also opens the popover a click on that tile shows.
/// Nothing else starts: no receiver on 48484, no discovery, no updater, no hotkeys; settings live in their own
/// defaults suite (`defaultsSuite`), so the installed Tailbolt's settings stay untouched.
@MainActor
enum DemoFailure {
    nonisolated static let kindName = ProcessInfo.processInfo.environment["TAILBOLT_DEMO_FAILED"]
    nonisolated static var isActive: Bool { kindName != nil }
    nonisolated static let showsPopover = ProcessInfo.processInfo.environment["TAILBOLT_DEMO_FAILED_POPOVER"] == "1"
    nonisolated static let defaultsSuite = "tailbolt-demo-failed"

    static func run() {
        let kind: SocketError.Kind = switch kindName {
        case "timeout": .timeout
        case "refused": .refused
        default: .other
        }
        let app = AppModel.shared
        app.useDemoTailnet()
        // A Mac like the real case (12-15: a friend's Mac, direct path), else whatever comes first.
        guard let device = app.devices.first(where: { $0.peer.os.lowercased() == "macos" }) ?? app.devices.first else { return }
        var raw = SocketError(String(localized: "Connection to \(device.peer.address): \(String(cString: strerror(ETIMEDOUT)))"))
        raw.kind = kind
        let reason = kind == .other ? String(localized: "Connection lost: \(String(cString: strerror(ECONNRESET)))")
                                    : OutgoingTransfer.connectAdvice(raw, device: device.peer.displayName, isMac: device.peer.os.lowercased() == "macos").message
        let item = TransferItem(direction: .outgoing, deviceID: device.id, peerName: device.name, peerArt: device.art, names: ["Slides.key"])
        item.failureKind = kind
        item.state = .failed(reason)
        item.finishedAt = Date()
        app.transfers.insert(item, at: 0)
        ShelfController.shared.model.sent[device.id] = item
        let screen = NSScreen.main?.visibleFrame ?? .zero
        ShelfController.shared.show(at: NSPoint(x: screen.midX, y: screen.midY))
    }
}
#endif
