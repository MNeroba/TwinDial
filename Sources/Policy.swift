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
        let words = tokens(output)
        let matches = names.indices.filter { index in
            let model = tokens(names[index])
            return !model.isEmpty && (model == words || model.contains {
                $0.count >= 4 && $0.contains(where: { $0.isNumber }) && words.contains($0)
            })
        }
        return matches.count == 1 ? matches.first : nil
    }
}
