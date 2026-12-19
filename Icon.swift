import AppKit

for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let s = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: s, pixelsHigh: s,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x: CGFloat(s)/1024, y: CGFloat(s)/1024)
        let box = NSBezierPath(roundedRect: NSRect(x: 100,y: 100,width: 824,height: 824),xRadius: 190,yRadius: 190)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width:0,height: -14), blur: 24)
        NSColor.black.setFill()
        box.fill()
        ctx.restoreGState()
        NSGradient(starting: NSColor(srgbRed:0.04,green:0.06,blue:0.11,alpha:1),
                   ending: NSColor(srgbRed:0.16,green:0.22,blue:0.31,alpha:1))!.draw(in: box, angle: 75)
        ctx.translateBy(x: 512, y: 512)
        ctx.rotate(by: -0.23)
        for (i,h) in [160,340,525,310,145].enumerated() {
            let path = NSBezierPath(roundedRect: NSRect(x:i*114-271,y: -h/2,width:86,height:h), xRadius:43,yRadius:43)
            NSColor(srgbRed:0.3,green:0.99-CGFloat(i)*0.06,blue:0.73+CGFloat(i)*0.065,alpha:1).setFill()
            path.fill()
        }
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "")
        try bitmap.representation(using:.png,properties:[:])!.write(to: URL(fileURLWithPath: ".build/Lilt.iconset/\(name).png"))
    }
}

func chunk(_ type: String, _ payload: Data) -> Data {
    var length = UInt32(payload.count + 8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of: &length) { Data($0) } + payload
}
var images = Data()
for (size,normal,retina) in [(16,"icp4","ic11"),(32,"icp5","ic12"),(128,"ic07","ic13"),(256,"ic08","ic14"),(512,"ic09","ic10")] {
    for (suffix,code) in [("",normal),("@2x",retina)] {
        let path = ".build/Lilt.iconset/icon_\(size)x\(size)\(suffix).png"
        images.append(chunk(code, try Data(contentsOf:URL(fileURLWithPath:path))))
    }
}
try chunk("icns",images).write(to:URL(fileURLWithPath:".build/Lilt.icns"))
