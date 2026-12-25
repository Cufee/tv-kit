#if os(macOS)
import Foundation

/// A sign-in kept in a file only this user can read.
///
/// The Keychain ties an item to the exact build that made it unless the app is signed for a developer
/// team. After an update it asks for permission in a dialog a remote can't answer, and the app hangs.
public struct TVSecretFile: Sendable {
    private let url: URL

    /// - Parameter name: The file's name in the app's Application Support folder.
    public init(_ name: String) {
        url = URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName, directoryHint: .isDirectory)
            .appending(path: name)
    }

    /// Nil when nothing is saved.
    public func load() throws -> Data? {
        do { return try Data(contentsOf: url) } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    public func save(_ data: Data) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        // Private from the start, then moved into place.
        let new = url.appendingPathExtension("new")
        try? manager.removeItem(at: new)
        guard manager.createFile(atPath: new.path, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(new.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    public func delete() throws {
        do { try FileManager.default.removeItem(at: url) } catch CocoaError.fileNoSuchFile {}
    }
}
#endif
