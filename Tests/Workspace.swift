import Foundation
import CryptoKit

@main
struct WorkspaceTests {
    static func main() throws {
        for (key, pair) in Language.terms {
            precondition(!pair.ru.isEmpty && !pair.lv.isEmpty)
            precondition(Language.text(key, code: "en") == key)
            precondition(Language.text(key, code: "ru") == pair.ru)
            precondition(Language.text(key, code: "lv") == pair.lv)
        }
        for item in DeskRule.Trigger.allCases { precondition(Language.terms[item.rawValue] != nil) }
        precondition(Language.text("Brightness", code: "ru") == "Яркость")
        precondition(Language.text("Brightness", code: "lv") == "Spilgtums")
        var p = DeskProfile(name: "Night")
        p.lights["display"] = -0.5
        p.awake = .system
        p.duration = .eightHours
        var rule = DeskRule(profile: p.id)
        let a = DeskSnapshot(minute: 1319)
        var b = DeskSnapshot(minute: 1320)
        precondition(rule.fires(previous: a, current: b))
        precondition(!rule.fires(previous: b, current: b))
        b.audio.insert("headphones")
        b.apps.insert("com.example.editor")
        b.displays.insert("display")
        b.ac = true
        b.processes.insert("swift")
        for (start, end, value) in [(DeskRule.Trigger.audio, DeskRule.Trigger.audioOff, "headphones"),
                                    (.app, .quit, "com.example.editor"), (.screen, .screenOff, "display"),
                                    (.process, .exit, "swift"), (.ac, .battery, "")] {
            rule.trigger = start
            rule.value = value
            precondition(rule.fires(previous: a, current: b))
            precondition(!rule.fires(previous: b, current: b))
            rule.trigger = end
            precondition(rule.fires(previous: b, current: a))
            precondition(!rule.fires(previous: a, current: b))
        }
        rule.enabled = false
        precondition(!rule.fires(previous: b, current: a))
        let encoded = try JSONEncoder().encode(DeskData(profiles: [p], rules: [rule]))
        let decoded = try JSONDecoder().decode(DeskData.self, from: encoded)
        precondition(decoded.profiles == [p] && decoded.rules == [rule])
        let content = Data("test".utf8)
        let hash = SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
        let file = "TwinDial-0.10.0-macos-arm64.zip"
        let asset = ReleaseAsset(name: file, size: 4, digest: "sha256:" + hash,
              browser_download_url: "https://github.com/MNeroba/TwinDial/releases/download/v0.10.0/" + file)
        let release = ReleaseInfo(tag_name: "v0.10.0", draft: false, prerelease: false, assets: [asset])
        precondition(release.newer(than: "0.9.9") && !release.newer(than: "1.0.0"))
        precondition(release.package == asset && ReleaseInfo.valid(content, asset: asset))
        precondition(!ReleaseInfo.valid(Data("oops".utf8), asset: asset))
        precondition(ReleaseInfo.components("0.1.1.dev") == nil && ReleaseInfo.components("../1") == nil)
        print("Workspace and update tests passed")
    }
}
