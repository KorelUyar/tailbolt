import Foundation
import Testing
@testable import Tailbolt
@testable import TailboltCore

/// A failed send says on the device tile why it failed, and the tooltip / click popover carry the next step.
@Suite struct FailureHintTests {
    private func error(_ kind: SocketError.Kind) -> SocketError {
        var e = SocketError("Connection to 100.64.0.9: raw")
        e.kind = kind
        return e
    }

    @Test func tileLabels() {
        #expect(OutgoingTransfer.tileLabel(.timeout) == "Not answering")
        #expect(OutgoingTransfer.tileLabel(.refused) == "Tailbolt closed")
        #expect(OutgoingTransfer.tileLabel(.other) == "Failed")
    }

    @Test func adviceForTimeoutOnAMac() {
        let a = OutgoingTransfer.connectAdvice(error(.timeout), device: "Sara’s MacBook", isMac: true)
        #expect(a.kind == .timeout)
        #expect(a.message.hasPrefix("Sara’s MacBook isn’t answering."))
        #expect(a.message.contains("Tailscale menu → Allow incoming connections"))
    }

    @Test func adviceForTimeoutElsewhere() {
        let a = OutgoingTransfer.connectAdvice(error(.timeout), device: "Pixel", isMac: false)
        #expect(a.kind == .timeout)
        #expect(a.message.contains("On that device, Tailscale must allow incoming connections"))
        #expect(!a.message.contains("Tailscale menu"))
    }

    @Test func adviceForRefused() {
        let a = OutgoingTransfer.connectAdvice(error(.refused), device: "Mac mini", isMac: true)
        #expect(a.kind == .refused)
        #expect(a.message == "Mac mini is online but Tailbolt isn’t open there. Ask them to open Tailbolt.")
    }

    @Test func otherErrorsStayAsTheyAre() {
        let a = OutgoingTransfer.connectAdvice(error(.other), device: "Mac mini", isMac: true)
        #expect(a.kind == .other)
        #expect(a.message == "Connection to 100.64.0.9: raw")
    }

    @MainActor private func failed(_ kind: SocketError.Kind, _ reason: String, secondsAgo: TimeInterval = 1) -> TransferItem {
        let t = TransferItem(direction: .outgoing, deviceID: "d", peerName: "Sara’s MacBook",
                             peerArt: DeviceArt.make(os: "macOS", name: "Sara’s MacBook", model: nil), names: ["a.pdf"])
        t.failureKind = kind
        t.state = .failed(reason)
        t.finishedAt = Date().addingTimeInterval(-secondsAgo)
        return t
    }

    @MainActor @Test func tileStatusUsesTheShortLabel() {
        let advice = OutgoingTransfer.connectAdvice(error(.timeout), device: "Sara’s MacBook", isMac: true).message
        #expect(DeviceBubble.status(of: failed(.timeout, advice), wide: true)?.text == "Not answering")
        #expect(DeviceBubble.status(of: failed(.refused, "x"), wide: false)?.text == "Tailbolt closed")
        #expect(DeviceBubble.status(of: failed(.other, "Connection lost"), wide: false)?.text == "Failed")
    }

    @MainActor @Test func adviceOnlyForKnownKinds() {
        #expect(failed(.timeout, "Sara’s MacBook isn’t answering. …").failureAdvice == "Sara’s MacBook isn’t answering. …")
        #expect(failed(.other, "Connection lost").failureAdvice == nil)
    }

    @MainActor @Test func adviceStaysLongerThanEightSeconds() {
        // 20 s after the failure: still shown when it carries advice, gone (as before, 8 s) otherwise.
        #expect(DeviceBubble.status(of: failed(.timeout, "advice", secondsAgo: 20), wide: false)?.text == "Not answering")
        #expect(DeviceBubble.status(of: failed(.other, "Connection lost", secondsAgo: 20), wide: false) == nil)
        #expect(DeviceBubble.status(of: failed(.timeout, "advice", secondsAgo: 31), wide: false) == nil)
    }

    /// A real connect to a closed port: the transfer fails with kind `.refused` and the advice as its reason.
    @Test func refusedConnectCarriesTheKind() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tailbolt-test-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        // Bind and close a listener: its port is free and nothing listens there.
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) } }
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        let port = UInt16(bigEndian: addr.sin_port)
        close(fd)

        let t = try OutgoingTransfer(host: "127.0.0.1", port: port, urls: [file], myName: "Test")
        t.peerName = "Mac mini"
        t.peerIsMac = true
        let done = DispatchSemaphore(value: 0)
        let seen = Seen()
        t.onStateChange = { s in
            if case .failed(let r) = s { seen.set(t.failureKind, r); done.signal() }
        }
        t.start()
        #expect(done.wait(timeout: .now() + 10) == .success)
        #expect(seen.kind == .refused)
        #expect(seen.reason == "Mac mini is online but Tailbolt isn’t open there. Ask them to open Tailbolt.")
    }
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var kind: SocketError.Kind?
    private(set) var reason: String?
    func set(_ k: SocketError.Kind, _ r: String) { lock.lock(); kind = k; reason = r; lock.unlock() }
}
