import SwiftUI
import ImageIO
import UniformTypeIdentifiers

let catalog = URL(filePath: CommandLine.arguments[1])

func draw(_ logo: ColorStyle.Logo, to url: URL) throws {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!, size = CGSize(width: 1024, height: 1024)
    let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.translateBy(x: 0, y: 1024)
    context.scaleBy(x: 1, y: -1)
    func fill(_ hex: UInt32, _ path: CGPath) {
        context.setFillColor(CGColor(colorSpace: space, components: [16, 8, 0].map { CGFloat((hex >> $0) & 0xFF) / 255 } + [1])!)
        context.addPath(path)
        context.fillPath()
    }
    let page = CGRect(origin: .zero, size: size)
    fill(logo.background, CGPath(rect: page, transform: nil))
    fill(logo.top, LogoBar(index: 0).path(in: page).cgPath)
    fill(logo.bottom, LogoBar(index: 1).path(in: page).cgPath)
    let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(file, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(file) else { throw CocoaError(.fileWriteUnknown) }
}

for style in ColorStyle.allCases {
    let name = style.iconName ?? "AppIcon", folder = catalog.appending(path: "\(name).appiconset")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try draw(style.logo, to: folder.appending(path: "\(name).png"))
    // Tinted icons are gray: iOS adds the color.
    try draw(.init(background: 0x000000, top: 0xFFFFFF, bottom: 0xA6A6A6), to: folder.appending(path: "\(name)-Tinted.png"))
    func image(_ file: String, _ look: String?) -> String {
        let appearance = look.map { "\"appearances\" : [ { \"appearance\" : \"luminosity\", \"value\" : \"\($0)\" } ], " } ?? ""
        return "    { \(appearance)\"filename\" : \"\(file)\", \"idiom\" : \"universal\", \"platform\" : \"ios\", \"size\" : \"1024x1024\" }"
    }
    // The backgrounds are already dark, so dark mode keeps the same icon.
    let images = [image("\(name).png", nil), image("\(name).png", "dark"), image("\(name)-Tinted.png", "tinted")].joined(separator: ",\n")
    try "{\n  \"images\" : [\n\(images)\n  ],\n  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }\n}\n"
        .write(to: folder.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
}
print("Drew \(ColorStyle.allCases.count) icons")
