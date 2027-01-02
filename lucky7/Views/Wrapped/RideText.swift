// Views/Wrapped/RideText.swift
// Turns words into pictures: road paint, the green sign, titles and stickers.

import CoreText
import UIKit

nonisolated enum RideText {
    static func brand(_ size: CGFloat) -> UIFont { UIFont(name: "SpecialGothicExpandedOne-Regular", size: size)! }

    private static func bitmap(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    private static func line(_ s: String, _ font: UIFont, _ color: UIColor = .white, kern: CGFloat = 0) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern]))
    }

    private static func width(_ l: CTLine) -> CGFloat { CTLineGetTypographicBounds(l, nil, nil, nil) }

    // MARK: - Things in the ride

    /// Letters stretched like real road paint. `height` is each line's share of the picture, `width` how much of the lane it fills.
    static func road(_ lines: [(text: String, height: CGFloat, width: CGFloat)]) -> CGImage {
        let c = bitmap(1024, 1400)
        var y: CGFloat = 0
        for l in lines {
            let h = l.height * 1400, t = line(l.text, brand(100)), ink = CTLineGetBoundsWithOptions(t, .useGlyphPathBounds)
            c.saveGState()
            c.translateBy(x: 512, y: 1400 - (y + h * 0.92))
            c.scaleBy(x: 1000 * l.width / width(t), y: h * 0.82 / ink.height)
            c.textPosition = CGPoint(x: -width(t) / 2, y: -ink.minY)
            CTLineDraw(t, c)
            c.restoreGState()
            y += h
        }
        return c.makeImage()!
    }

    /// The green sign: the text is cut into 66 x 39 lamps that are on or off.
    static func sign(_ text: String) -> CGImage {
        let cols = 66, rows = 39
        var size: CGFloat = 31, t = line(text, brand(size)), ink = CTLineGetBoundsWithOptions(t, .useGlyphPathBounds)
        if ink.width > 54 {
            size *= 54 / ink.width
            t = line(text, brand(size))
            ink = CTLineGetBoundsWithOptions(t, .useGlyphPathBounds)
        }
        let small = CGContext(data: nil, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        small.textPosition = CGPoint(x: ((CGFloat(cols) - ink.width) / 2 - ink.minX).rounded(), y: ((CGFloat(rows) - ink.height) / 2 - ink.minY).rounded())
        CTLineDraw(t, small)
        let lamps = small.data!.bindMemory(to: UInt8.self, capacity: cols * rows)

        let c = bitmap(cols * 16, rows * 16)
        c.setFillColor(red: 1 / 255, green: 2 / 255, blue: 3 / 255, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: cols * 16, height: rows * 16))
        for y in 0..<rows {
            for x in 0..<cols {
                let on = lamps[y * cols + x] > 110, r: CGFloat = on ? 6.6 : 4.5
                c.setFillColor(on ? CGColor(srgbRed: 31 / 255, green: 240 / 255, blue: 90 / 255, alpha: 1) : CGColor(srgbRed: 10 / 255, green: 15 / 255, blue: 20 / 255, alpha: 1))
                c.fillEllipse(in: CGRect(x: CGFloat(x * 16 + 8) - r, y: CGFloat((rows - 1 - y) * 16 + 8) - r, width: r * 2, height: r * 2))
            }
        }
        return c.makeImage()!
    }

    /// White stripes of the crossing.
    static func zebra() -> CGImage {
        let c = bitmap(992, 128)
        c.setFillColor(gray: 1, alpha: 1)
        for i in 0..<11 { c.fill(CGRect(x: i * 94, y: 0, width: 52, height: 128)) }
        return c.makeImage()!
    }

    static func plain(_ color: UIColor) -> CGImage {
        let c = bitmap(8, 8)
        c.setFillColor(color.cgColor)
        c.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        return c.makeImage()!
    }

    /// Stands in a window when a session has no video: its title and how long it was.
    @MainActor static func sessionCard(_ title: String, _ duration: String, wide: Bool) -> CGImage {
        let size = wide ? CGSize(width: 940, height: 540) : CGSize(width: 405, height: 540)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { r in
            UIColor(red: 0.09, green: 0.5, blue: 0.9, alpha: 1).setFill()
            r.fill(CGRect(origin: .zero, size: size))
            let titleFont = brand(44), timeFont = brand(68), max = size.width - 60
            let lines = WrapTextLayout.lines(for: title, font: titleFont, maxWidth: max, maxLines: 4, truncatesOverflow: true).lines
            var y = (size.height - CGFloat(lines.count) * 52 - 110) / 2
            func draw(_ s: String, _ font: UIFont) {
                let w = (s as NSString).size(withAttributes: [.font: font]).width, k = min(1, max / w), f = font.withSize(font.pointSize * k)
                (s as NSString).draw(at: CGPoint(x: (size.width - w * k) / 2, y: y), withAttributes: [.font: f, .foregroundColor: UIColor.white])
            }
            for l in lines {
                draw(l, titleFont)
                y += 52
            }
            y += 20
            draw(duration, timeFont)
        }.cgImage!
    }

    // MARK: - Titles

    /// One title with its soft dark shadow and blue glow, at 2x. `rect` is where it goes on the 402 x 874 canvas.
    static func title(_ lines: [String], top: CGFloat, size: CGFloat, maxWidth: CGFloat, brandFont: Bool) -> (picture: CGImage, rect: CGRect) {
        let pad: CGFloat = 40, w: CGFloat = 402 + pad * 2
        func make(_ s: CGFloat) -> [CTLine] { lines.map { line($0, brandFont ? brand(s) : .systemFont(ofSize: s, weight: .semibold), kern: brandFont ? -0.01 * s : 0) } }
        // a long day name or hour count gets smaller instead of running off the screen
        let widest = make(size).map(width).max()!, fitted = size * min(1, maxWidth / widest), made = make(fitted)
        let font = brandFont ? brand(fitted) : UIFont.systemFont(ofSize: fitted, weight: .semibold)
        let lineHeight = fitted * (brandFont ? 1.08 : 1.4), textHeight = lineHeight * CGFloat(lines.count), h = textHeight + pad * 2

        let c = bitmap(Int(w * 2), Int((h * 2).rounded(.up)))
        c.scaleBy(x: 2, y: 2)
        func draw() {
            for (i, l) in made.enumerated() {
                let baseline = lineHeight * CGFloat(i) + (lineHeight - (font.ascender - font.descender)) / 2 + font.ascender
                c.textPosition = CGPoint(x: (w - width(l)) / 2, y: h - pad - baseline)
                CTLineDraw(l, c)
            }
        }
        // shadow sizes are in pixels, they ignore the 2x scale
        for blur in [64, 40, 22] as [CGFloat] {
            c.setShadow(offset: .zero, blur: blur, color: CGColor(srgbRed: 0, green: 9 / 255, blue: 25 / 255, alpha: 1))
            draw()
        }
        if brandFont {
            c.setShadow(offset: .zero, blur: 12, color: CGColor(srgbRed: 43 / 255, green: 155 / 255, blue: 1, alpha: 0.6))
            draw()
        }
        c.setShadow(offset: .zero, blur: 0, color: nil)
        draw()
        return (c.makeImage()!, CGRect(x: -pad, y: top - pad, width: w, height: h))
    }

    // MARK: - Stickers

    /// Black letters with a white edge, a little crooked, same as the 2026 WRAPPEDDDD logo. Drawn at 3x.
    static func sticker(_ text: String, size: CGFloat, maxWidth: CGFloat, edge: CGFloat) -> UIImage {
        let full = width(line(text, brand(size))), font = brand(size * min(1, maxWidth / full))
        let t = line(text, font, .black), w = width(t), h = font.pointSize, tilt: CGFloat = 0.05
        let box = CGSize(width: w + edge * 2 + 10, height: h + w * tilt + edge * 2 + 14)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: box, format: format).image { r in
            let c = r.cgContext
            c.translateBy(x: box.width / 2, y: box.height / 2)
            c.scaleBy(x: 1, y: -1)
            c.rotate(by: tilt)
            let start = CGPoint(x: -w / 2, y: -font.capHeight / 2)
            c.setLineJoin(.round)
            func outline(_ color: UIColor, _ thickness: CGFloat, down: CGFloat) {
                let l = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .kern: 0, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]))
                c.setTextDrawingMode(.stroke)
                c.setStrokeColor(color.cgColor)
                c.setLineWidth(thickness)
                c.textPosition = CGPoint(x: start.x, y: start.y - down)
                CTLineDraw(l, c)
            }
            outline(.black, edge + 3, down: 4)
            outline(.white, edge, down: 0)
            c.setTextDrawingMode(.fill)
            c.textPosition = start
            CTLineDraw(t, c)
        }
    }
}
