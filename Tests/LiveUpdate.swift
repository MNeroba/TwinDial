import Foundation

// Run the app's scheduled check with the old bundle version embedded in this test executable.
@main
struct LiveUpdate {
    @MainActor
    static func main() async throws {
        let updater = Updater()
        guard updater.version == "0.5.0" else { fatalError("Missing baseline Info.plist") }
        updater.scheduled(install: false)
        while updater.busy { try await Task.sleep(for: .milliseconds(100)) }
        guard let release = updater.available, let asset = release.package,
              let url = URL(string: asset.browser_download_url) else {
            fatalError("No compatible stable update from GitHub: \(updater.status)")
        }
        let expected = CommandLine.arguments[1]
        guard expected.isEmpty || release.version == expected else {
            fatalError("Expected \(expected) as latest, received \(release.version)")
        }
        let (bytes, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https",
              ReleaseInfo.valid(bytes, asset: asset) else { fatalError("Invalid GitHub update ZIP") }
        try bytes.write(to: URL(fileURLWithPath: "staged/TwinDial.zip"), options: .atomic)
        try release.version.write(toFile: "version", atomically: true, encoding: .utf8)
        print("Scheduled check: \(updater.version) -> \(release.version), ZIP SHA-256 verified")
    }
}
