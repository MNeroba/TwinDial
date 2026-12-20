// Adapted 2026-12-20 from aquitaine/OpenDisplay, GPL-3.0-or-later. See NOTICE.
import Foundation

/// Pure scoring that pairs a display with its DDC I2C service when a Mac drives several externals.
///
/// On Apple Silicon each external display exposes one `DCPAVServiceProxy` (the I2C channel DDC/CI
/// runs over), and the display node next to it (`AppleCLCD2`) carries the panel's EDID-derived
/// `ProductAttributes` (manufacturer, product id, serial). Matching the CG display to a service *by
/// enumeration order* silently controls the wrong monitor whenever IOKit and Core Graphics disagree
/// on ordering. Require a unique match in both directions.
public enum DDCServiceMatcher {
    /// The identity attributes an IORegistry display-service candidate advertises
    /// (`DisplayAttributes` → `ProductAttributes` on the AppleCLCD2 node). All optional: real-world
    /// registries omit any of these, and a candidate with none simply scores zero.
    public struct Candidate: Hashable, Sendable {
        /// Numeric EDID vendor id (`LegacyManufacturerID`), e.g. Samsung = 0x4C2D.
        public var legacyManufacturerID: Int?
        /// Three-letter PnP id (`ManufacturerID`), e.g. "SAM" — converted for scoring when the
        /// numeric field is missing.
        public var manufacturerID: String?
        /// EDID product code (`ProductID`).
        public var productID: Int?
        /// EDID numeric serial (`SerialNumber`). Zero means "not set" and never matches.
        public var serialNumber: Int?

        public init(legacyManufacturerID: Int? = nil, manufacturerID: String? = nil,
                    productID: Int? = nil, serialNumber: Int? = nil) {
            self.legacyManufacturerID = legacyManufacturerID
            self.manufacturerID = manufacturerID
            self.productID = productID
            self.serialNumber = serialNumber
        }
    }

    /// The CG-side identity of the display we want a service for (`CGDisplayVendorNumber` /
    /// `CGDisplayModelNumber` / `CGDisplaySerialNumber`). Zeros are treated as "unknown".
    public struct Target: Hashable, Sendable {
        public var vendorNumber: Int
        public var productNumber: Int
        public var serialNumber: Int

        public init(vendorNumber: Int, productNumber: Int, serialNumber: Int) {
            self.vendorNumber = vendorNumber
            self.productNumber = productNumber
            self.serialNumber = serialNumber
        }
    }

    /// EDID PnP id → numeric vendor: three letters A–Z packed as 5-bit values (A = 1) into a
    /// big-endian 16-bit word, e.g. "SAM" → 0x4C2D, "GSM" → 0x1E6D. Nil for anything that isn't
    /// exactly three ASCII letters — matching on a malformed id would be a false positive.
    public static func vendorNumber(fromPNP id: String) -> Int? {
        let letters = Array(id.uppercased().unicodeScalars)
        guard letters.count == 3, letters.allSatisfy({ (65...90).contains($0.value) }) else { return nil }
        return letters.reduce(0) { ($0 << 5) | (Int($1.value) - 64) }
    }

    /// Unknown fields carry no evidence. Any known conflict rules out the pair.
    /// Require at least two matching fields (a product code alone is vendor-local).
    static func score(_ candidate: Candidate, against target: Target) -> Int {
        let vendor = candidate.legacyManufacturerID.flatMap { $0 == 0 ? nil : $0 }
            ?? candidate.manufacturerID.flatMap(vendorNumber(fromPNP:))
        let fields = [(vendor, target.vendorNumber, 1),
                      (candidate.productID, target.productNumber, 2),
                      (candidate.serialNumber, target.serialNumber, 4)]
        var score = 0
        for (field, expected, weight) in fields {
            guard let field, field != 0, expected != 0 else { continue }
            guard field == expected else { return 0 }
            score += weight
        }
        return score.nonzeroBitCount >= 2 ? score : 0
    }

    private static func uniqueBest(_ scores: [Int]) -> Int? {
        guard let best = scores.max(), best > 0, let index = scores.firstIndex(of: best),
              index == scores.lastIndex(of: best) else { return nil }
        return index
    }

    static func match(_ index: Int, targets: [Target], candidates: [Candidate?]) -> Int? {
        guard targets.indices.contains(index) else { return nil }
        let scores = candidates.map { candidate in
            candidate.map { score($0, against: targets[index]) } ?? 0
        }
        guard let winner = uniqueBest(scores), let candidate = candidates[winner],
              uniqueBest(targets.map { score(candidate, against: $0) }) == index else { return nil }
        return winner
    }
}
