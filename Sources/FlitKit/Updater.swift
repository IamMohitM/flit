import Foundation
import Security

/// Finds new versions on GitHub and swaps them in. Every merge to main publishes one: see .github/workflows/release.yml.
public enum Updater {
    public struct Release: Equatable, Sendable {
        public let version: String
        public let download: URL
    }

    public struct Problem: LocalizedError {
        public let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    public static let releasesPage = URL(string: "https://github.com/IamMohitM/flit/releases/latest")!
    static let feed = URL(string: "https://api.github.com/repos/IamMohitM/flit/releases/latest")!
    /// Only Flit, signed with our Developer ID certificate, is ever installed.
    static let requirement = """
    identifier "dev.flit.switcher" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists \
    and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "XRKLB5X7XZ"
    """

    public static var currentVersion: String { version(of: Bundle.main) ?? "0" }

    /// The latest release if it is newer than this copy, otherwise nil.
    public static func check() async throws -> Release? {
        var request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: break
        case 404: return nil // Nothing published yet.
        case 403, 429: throw Problem("GitHub is limiting requests from your network. Try again in an hour.")
        default: throw Problem("GitHub did not answer as expected. Try again later.")
        }
        let latest = try parse(data)
        return isNewer(latest.version, than: currentVersion) ? latest : nil
    }

    /// Downloads, checks and installs a release over the running app. Relaunch afterwards to use it.
    public static func install(_ release: Release) async throws {
        let app = Bundle.main.bundleURL
        try checkReplaceable(app)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (file, response) = try await session.download(from: release.download)
        defer { try? FileManager.default.removeItem(at: file) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem("The download failed. Try again later.") }
        try await Task.detached { try replace(app, fromImage: file, version: release.version) }.value
    }

    // MARK: Steps

    static func parse(_ data: Data) throws -> Release {
        struct Answer: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL }
            let tag_name: String
            let assets: [Asset]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data),
              let asset = answer.assets.first(where: { $0.name == "Flit.dmg" }), asset.browser_download_url.scheme == "https"
        else { throw Problem("The latest release has no download.") }
        let tag = answer.tag_name
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, download: asset.browser_download_url)
    }

    static func isNewer(_ version: String, than current: String) -> Bool {
        current.compare(version, options: .numeric) == .orderedAscending
    }

    static func replace(_ app: URL, fromImage image: URL, version: String) throws {
        let files = FileManager.default
        try checkReplaceable(app)
        // On the same disk as the app, so the final swap is a rename and can't stop half way.
        let work = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: work) }
        let mount = work.appendingPathComponent("image"), copy = work.appendingPathComponent("Flit.app")
        try files.createDirectory(at: mount, withIntermediateDirectories: false)
        guard run("/usr/bin/hdiutil", "attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-quiet", "-mountpoint", mount.path)
        else { throw Problem("The download could not be opened. Try again later.") }
        defer { _ = run("/usr/bin/hdiutil", "detach", mount.path, "-force", "-quiet") }
        try files.copyItem(at: mount.appendingPathComponent("Flit.app"), to: copy)
        try verify(copy, version: version) // The copy, so what was checked is what gets installed.
        _ = try files.replaceItemAt(app, withItemAt: copy)
    }

    static func verify(_ app: URL, version expected: String) throws {
        var code: SecStaticCode?
        var rule: SecRequirement?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &rule) == errSecSuccess, let rule,
              SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess
        else { throw Problem("The download is not signed by Flit's developer, so it was not installed.") }
        guard let bundle = Bundle(url: app), version(of: bundle) == expected
        else { throw Problem("The download is not the version it claims to be, so it was not installed.") }
        #if arch(arm64)
        let chip = NSBundleExecutableArchitectureARM64
        #else
        let chip = NSBundleExecutableArchitectureX86_64
        #endif
        guard bundle.executableArchitectures?.contains(NSNumber(value: chip)) == true
        else { throw Problem("Flit \(expected) does not run on this Mac's chip. Build it from source instead.") }
        let minimum = bundle.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String ?? "0"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        guard !isNewer(minimum, than: "\(os.majorVersion).\(os.minorVersion)")
        else { throw Problem("Flit \(expected) needs macOS \(minimum) or later.") }
    }

    private static func checkReplaceable(_ app: URL) throws {
        let files = FileManager.default
        guard app.pathExtension == "app", files.isWritableFile(atPath: app.path), files.isWritableFile(atPath: app.deletingLastPathComponent().path)
        else { throw Problem("Flit can't replace itself in this folder. Move it to Applications, or download the new version yourself.") }
    }

    private static func version(of bundle: Bundle) -> String? {
        bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    private static func run(_ tool: String, _ arguments: String...) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: tool)
        task.arguments = arguments
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }
}
