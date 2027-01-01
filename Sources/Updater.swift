import AppKit
import CryptoKit

struct ReleaseAsset: Decodable, Equatable {
    let name: String
    let size: Int
    let digest: String?
    let browser_download_url: String
}

struct ReleaseInfo: Decodable {
    let tag_name: String
    let draft: Bool
    let prerelease: Bool
    let assets: [ReleaseAsset]

    var version: String { String(tag_name.dropFirst()) }
    static func components(_ raw: String) -> [Int]? {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        let values = parts.compactMap { Int($0) }
        guard values.count == 3, values.allSatisfy({ $0 >= 0 }),
              values.map(String.init).joined(separator: ".") == raw else { return nil }
        return values
    }
    func newer(than local: String) -> Bool {
        guard !draft, !prerelease, tag_name.first == "v", let next = Self.components(version),
              let current = Self.components(local) else { return false }
        return current.lexicographicallyPrecedes(next)
    }
    var package: ReleaseAsset? {
        guard Self.components(version) != nil else { return nil }
        let name = "TwinDial-\(version)-macos-arm64.zip"
        let url = "https://github.com/MNeroba/TwinDial/releases/download/v\(version)/" + name
        return assets.first { $0.name == name && $0.browser_download_url == url && (1...50000000).contains($0.size)
            && $0.digest?.hasPrefix("sha256:") == true && $0.digest?.count == 71 }
    }
    static func valid(_ bytes: Data, asset: ReleaseAsset) -> Bool {
        bytes.count == asset.size && asset.digest == "sha256:" + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
final class Updater: ObservableObject {
    static let releases = URL(string: "https://github.com/MNeroba/TwinDial/releases/latest")!
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    @Published private(set) var status = ""
    @Published private(set) var available: ReleaseInfo?
    @Published private(set) var busy = false
    @Published private(set) var ready = false
    private var prepared: URL?
    private var restart = false
    private let defaults = UserDefaults.standard
    private var next = Date.distantPast
    private var generation = 0
    var lastSuccess: Date? { defaults.object(forKey: "releaseCheck") as? Date }
    func discard() {
        generation += 1
        if let prepared { try? FileManager.default.removeItem(at: prepared) }
        prepared = nil
        ready = false
        status = available.map { L("Available") + " " + $0.version } ?? ""
    }

    private func failure(_ error: Error) {
        next = Date().addingTimeInterval(900)
        defaults.set(next, forKey: "retryUpdate")
        switch (error as? URLError)?.code {
        case .noPermissionsToReadFile: status = L("Check installation in Applications")
        case .cannotDecodeContentData, .cannotParseResponse: status = L("Package verification failed")
        default: status = L("Update failed. Retry in 15 minutes.")
        }
    }
    private let endpoint = URL(string: "https://api.github.com/repos/MNeroba/TwinDial/releases/latest")!

    // Inject only the release metadata transport in the live test. Package URLs,
    // release validation and downloads always use the production path.
    typealias Lookup = @MainActor (URLRequest) async throws -> (Data, URLResponse)
    private let lookup: Lookup

    init(lookup: @escaping Lookup = { try await URLSession.shared.data(for: $0) }) {
        self.lookup = lookup
    }

    func scheduled(install: Bool) {
        guard !busy, !ready, Date() >= next else { return }
        if let retry = defaults.object(forKey: "retryUpdate") as? Date {
            if retry <= Date() || retry.timeIntervalSinceNow > 900 { check(install: install) }
            return
        }
        next = Date().addingTimeInterval(3600)
        if let last = defaults.object(forKey: "releaseCheck") as? Date,
           (0..<86400).contains(Date().timeIntervalSince(last)) { return }
        check(install: install)
    }

    func check(install: Bool = false) {
        guard !busy, !ready else { return }
        busy = true
        let token = generation
        status = L("Checking…")
        Task {
            defer { busy = false }
            do {
                var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                request.setValue("TwinDial/" + version, forHTTPHeaderField: "User-Agent")
                let (data, response) = try await lookup(request)
                guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == endpoint else { throw URLError(.badServerResponse) }
                let release = try JSONDecoder().decode(ReleaseInfo.self, from: data)
                guard token == generation else { return }
                available = release.newer(than: version) ? release : nil
                status = available == nil ? L("Up to date") : L("Available") + " " + release.version
                if install, let available { try await stage(available) }
                if token != generation { discard(); return }
                defaults.removeObject(forKey: "retryUpdate")
                defaults.set(Date(), forKey: "releaseCheck")
            } catch { failure(error) }
        }
    }

    func install() {
        guard !busy, let available else { return }
        let token = generation
        busy = true
        Task {
            defer { busy = false }
            do {
                if !ready { try await stage(available) }
                guard generation == token else { discard(); return }
                restart = true
                NSApp.terminate(nil)
            } catch { failure(error) }
        }
    }

    private func stage(_ release: ReleaseInfo) async throws {
        let app = Bundle.main.bundleURL
        guard let asset = release.package, let url = URL(string: asset.browser_download_url),
              app.path == "/Applications/TwinDial.app",
              let attrs = try? FileManager.default.attributesOfItem(atPath: app.path),
              attrs[.type] as? FileAttributeType == .typeDirectory,
              (attrs[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              FileManager.default.isWritableFile(atPath: "/Applications") else { throw URLError(.noPermissionsToReadFile) }
        status = L("Downloading…")
        let (bytes, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https",
              ReleaseInfo.valid(bytes, asset: asset) else { throw URLError(.cannotDecodeContentData) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try bytes.write(to: folder.appendingPathComponent("TwinDial.zip"), options: .atomic)
            try await Task.detached {
                let script = app.appendingPathComponent("Contents/Resources/Update.sh")
                try FileManager.default.copyItem(at: script, to: folder.appendingPathComponent("Update.sh"))
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/bash")
                proc.arguments = [script.path, folder.path, release.version, "check"]
                try proc.run()
                proc.waitUntilExit()
                guard proc.terminationStatus == 0 else { throw URLError(.cannotParseResponse) }
            }.value
            prepared = folder
            ready = true
            status = L("Ready to install on quit")
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    func onQuit(automatic: Bool) {
        guard let prepared, let available else { return }
        guard automatic || restart else { try? FileManager.default.removeItem(at: prepared); return }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = [prepared.appendingPathComponent("Update.sh").path, prepared.path, available.version,
                          String(ProcessInfo.processInfo.processIdentifier), restart ? "open" : "quit"]
        do { try proc.run() } catch { NSLog("TwinDial update error: %@", error.localizedDescription) }
    }
}
