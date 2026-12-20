import Foundation
import CoreGraphics
import ImageIO

// Encode legacy small icons and PNG Retina representations.
let args = CommandLine.arguments
guard args.count == 3,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      image.width == image.height, image.width >= 1024 else { fatalError("Expected a square PNG ≥ 1024px") }

func chunk(_ code: String, _ bytes: Data) -> Data {
    var data = Data(code.utf8)
    var size = UInt32(bytes.count + 8).bigEndian
    withUnsafeBytes(of: &size) { data.append(contentsOf: $0) }
    data.append(bytes)
    return data
}

let slots = [("icp4", 16), ("ic11", 32), ("icp5", 32), ("ic12", 64),
             ("ic07", 128), ("ic13", 256), ("ic08", 256), ("ic14", 512),
             ("ic09", 512), ("ic10", 1024)]
var body = Data()
for (code, pixels) in slots {
    let settings = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary
    let png = NSMutableData()
    guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, settings),
          scaled.width == pixels, scaled.height == pixels,
          let output = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil)
    else { fatalError("Cannot create icon size \(pixels)") }
    CGImageDestinationAddImage(output, scaled, nil)
    precondition(CGImageDestinationFinalize(output))
    // Small non-Retina slots use planar RGB and a separate alpha mask.
    if code == "icp4" || code == "icp5" {
        var rgba = [UInt8](repeating: 0, count: pixels * pixels * 4)
        rgba.withUnsafeMutableBytes { bytes in
            let context = CGContext(data: bytes.baseAddress, width: pixels, height: pixels,
                bitsPerComponent: 8, bytesPerRow: pixels * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(scaled, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        }
        let alpha = stride(from: 3, to: rgba.count, by: 4).map { rgba[$0] }
        var rgb = Data()
        for channel in 0..<3 {
            // ICNS RLE accepts literal runs of up to 128 samples.
            for i in alpha.indices {
                if i % 128 == 0 { rgb.append(127) }
                let a = Int(alpha[i])
                rgb.append(a == 0 ? 0 : UInt8(clamping: (Int(rgba[i * 4 + channel]) * 255 + a / 2) / a))
            }
        }
        body.append(chunk(pixels == 16 ? "is32" : "il32", rgb))
        body.append(chunk(pixels == 16 ? "s8mk" : "l8mk", Data(alpha)))
    } else {
        body.append(chunk(code, png as Data))
    }
}
let result = chunk("icns", body)
try result.write(to: URL(fileURLWithPath: args[2]), options: .atomic)
guard let check = CGImageSourceCreateWithData(result as CFData, nil) else { fatalError("Invalid ICNS") }
let sizes = Set((0..<CGImageSourceGetCount(check)).compactMap { CGImageSourceCreateImageAtIndex(check, $0, nil)?.width })
precondition(sizes == Set(slots.map { $0.1 }), "Incomplete ICNS")
