import AppKit

/// How the Share extension hands files to the app. The tailbolt:// link carries only a one-time nonce;
/// the file paths go through a private named pasteboard that a web page cannot write. Before 2.3.4 the link
/// carried the paths themselves, so any web page could open tailbolt://send?path=~/.ssh/id_ed25519 and
/// pre-load that file onto the shelf. Compiled into the app and into the Share extension.
enum ShareHandoff {
    static let pasteboard = NSPasteboard.Name("com.korel.tailbolt.share-handoff")
    static let maxAge: TimeInterval = 60
    private static let type = NSPasteboard.PasteboardType("com.korel.tailbolt.handoff")

    private struct Payload: Codable { let nonce: String; let time: TimeInterval; let paths: [String] }

    /// Extension side: store the paths, return the link to open.
    static func offer(paths: [String], now: Date = Date()) -> URL? {
        let nonce = UUID().uuidString
        guard let data = try? JSONEncoder().encode(Payload(nonce: nonce, time: now.timeIntervalSince1970, paths: paths))
        else { return nil }
        let pb = NSPasteboard(name: pasteboard)
        pb.clearContents()
        pb.setData(data, forType: type)
        var c = URLComponents()
        c.scheme = "tailbolt"
        c.host = "send"
        c.queryItems = [URLQueryItem(name: "n", value: nonce)]
        return c.url
    }

    /// App side: the existing files handed over for this link, or none. Any `path=` in the link is ignored.
    /// The handoff is used up either way.
    static func take(_ link: URL, now: Date = Date()) -> [URL] {
        guard let comps = URLComponents(url: link, resolvingAgainstBaseURL: false), comps.host == "send",
              let nonce = comps.queryItems?.first(where: { $0.name == "n" })?.value, !nonce.isEmpty
        else { return [] }
        let pb = NSPasteboard(name: pasteboard)
        guard let data = pb.data(forType: type),
              let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.nonce == nonce else { return [] }
        pb.clearContents()
        let age = now.timeIntervalSince1970 - payload.time
        guard age >= -5, age <= maxAge else { return [] }
        return payload.paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}
