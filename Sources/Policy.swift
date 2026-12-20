import Foundation

enum Route: String {
    case probing = "Checking…", hdr = "HDR · macOS", ddc = "DDC/CI", dim = "Software"
    static func choose(hdr: Bool, adjustable: Bool, native: Float?, ddc: Bool) -> Route {
        if hdr, adjustable, let native, native.isFinite, (0...1).contains(native) { return .hdr }
        return ddc ? .ddc : .dim
    }
}

enum Dial {
    static func clamp(_ value: Float) -> Float { value.isFinite ? min(1, max(0, value)) : 0 }
    static func reading(_ pair: (current: Int, max: Int)?) -> (Float, Int)? {
        guard let pair, (1...65535).contains(pair.max), (0...pair.max).contains(pair.current) else { return nil }
        return (Float(pair.current) / Float(pair.max), pair.max)
    }
    static func audioIndex(_ output: String, names: [String]) -> Int? {
        func tokens(_ text: String) -> [String] {
            text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        }
        func modelCode(_ token: String) -> Bool {
            guard token.count >= 4, token.contains(where: { $0.isNumber }),
                  token.contains(where: { $0.isLetter }) else { return false }
            if token.wholeMatch(of: /[0-9]+(p|i|hz|k|x[0-9]+)|hdmi[0-9]+|hdr[0-9]+|dp[0-9]+/) != nil {
                return false
            }
            return true
        }
        let words = tokens(output)
        guard !words.isEmpty else { return nil }
        let models = names.map(tokens)
        let exact = models.indices.filter { models[$0] == words }
        if !exact.isEmpty { return exact.count == 1 ? exact.first : nil }
        let matches = models.indices.filter { index in
            models[index].contains { modelCode($0) && words.contains($0) }
        }
        return matches.count == 1 ? matches.first : nil
    }
}
