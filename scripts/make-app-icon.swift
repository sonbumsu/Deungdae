// 로고(투명 PNG)에서 README용 로고와 iOS 앱 아이콘을 만든다.
//   swiftc -O scripts/make-app-icon.swift -o /tmp/make-app-icon
//   /tmp/make-app-icon <원본 로고.png> <출력 폴더> [배경색 hex=151519]
// 출력: logo.png (투명 여백을 자른 로고), AppIcon-1024.png (불투명 정사각형, 로고 90% 크기로 가운데)
// 배경색 151519는 로고의 원 안쪽 색이라 원 테두리가 배경에 묻힌다.
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
let src = URL(fileURLWithPath: args[1]), outDir = URL(fileURLWithPath: args[2])
let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(src as CFURL, nil)!, 0, nil)!
let w = image.width, h = image.height

// RGBA 버퍼로 그려서 픽셀 읽기
var pixels = [UInt8](repeating: 0, count: w * h * 4)
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

// 불투명한 부분의 경계 (CGContext는 아래가 0행)
var minX = w, minY = h, maxX = 0, maxY = 0
for y in 0..<h { for x in 0..<w where pixels[(y * w + x) * 4 + 3] > 24 {
    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
} }



func save(_ img: CGImage, _ name: String) {
    let url = outDir.appendingPathComponent(name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
}

// 1) 여백 자른 투명 로고 (가로 최대 1200)
let pad = 8
let crop = CGRect(x: max(minX - pad, 0), y: max(h - 1 - maxY - pad, 0),
                  width: min(maxX - minX + 1 + 2 * pad, w), height: min(maxY - minY + 1 + 2 * pad, h))
let cropped = image.cropping(to: crop)!
save(cropped, "logo.png")

// 2) 앱 아이콘 1024 불투명: 배경색은 인자(hex)로
let bg = args.count > 3 ? args[3] : "151519"
let v = Int(bg, radix: 16)!
let size = 1024
let icon = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                     bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
icon.setFillColor(CGColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255,
                          blue: CGFloat(v & 255) / 255, alpha: 1))
icon.fill(CGRect(x: 0, y: 0, width: size, height: size))
let cw = CGFloat(cropped.width), ch = CGFloat(cropped.height)
let scale = min(CGFloat(size) * 0.9 / cw, CGFloat(size) * 0.9 / ch)
let dw = cw * scale, dh = ch * scale
icon.interpolationQuality = .high
icon.draw(cropped, in: CGRect(x: (CGFloat(size) - dw) / 2, y: (CGFloat(size) - dh) / 2, width: dw, height: dh))
save(icon.makeImage()!, "AppIcon-1024.png")
