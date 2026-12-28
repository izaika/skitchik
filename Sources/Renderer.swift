import AppKit

/// One drawing routine for both the screen and the copied picture, so they cannot drift apart.
/// The context must be set up in image pixel coordinates.
enum Renderer {
    static func draw(_ base: BaseImage, _ items: [Item], in ctx: CGContext) {
        ctx.saveGState()
        ctx.interpolationQuality = .high
        ctx.draw(base.cg, in: base.bounds)
        ctx.restoreGState()
        // Blurs go first: they hide the picture, never the marks on top of it.
        for item in items where item.tool == .blur { drawBlur(item, base, in: ctx) }
        for item in items where item.tool != .blur { drawMark(item, base.unit, in: ctx) }
    }

    static func flatten(_ base: BaseImage, _ items: [Item]) -> CGImage? {
        let opaque = [CGImageAlphaInfo.none, .noneSkipLast, .noneSkipFirst].contains(base.cg.alphaInfo)
        let info: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
        guard let ctx = CGContext(data: nil, width: base.cg.width, height: base.cg.height,
                                  bitsPerComponent: 8, bytesPerRow: 0, space: base.space,
                                  bitmapInfo: info.rawValue) else { return nil }
        draw(base, items, in: ctx)
        return ctx.makeImage()
    }

    private static func drawMark(_ item: Item, _ unit: CGFloat, in ctx: CGContext) {
        let width = item.lineWidth(unit)
        let halo = item.halo(unit)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setLineCap(.round)

        switch item.tool {
        case .arrow:
            let path = arrowPath(from: item.start, to: item.end, width: width)
            ctx.setLineJoin(.round)
            ctx.setStrokeColor(item.ink.outline.cgColor)
            ctx.setLineWidth(halo * 2)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.setFillColor(item.ink.color.cgColor)
            ctx.addPath(path)
            ctx.fillPath()
        case .ellipse, .rect, .roundRect:
            let path = framePath(item, unit)
            ctx.setLineJoin(item.tool == .rect ? .miter : .round)
            for (color, lineWidth) in [(item.ink.outline, width + halo * 2), (item.ink.color, width)] {
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(lineWidth)
                ctx.addPath(path)
                ctx.strokePath()
            }
        case .text:
            drawText(item, unit, in: ctx)
        case .blur:
            break
        }
    }

    private static func drawText(_ item: Item, _ unit: CGFloat, in ctx: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ctx.setLineJoin(.round)
        let box = item.bounds(unit)
        let font = item.font(unit)
        // strokeWidth is a percentage of the font size; positive means stroke only.
        let passes: [[NSAttributedString.Key: Any]] = [
            [.font: font, .strokeColor: item.ink.outline, .strokeWidth: 20],
            [.font: font, .foregroundColor: item.ink.color],
        ]
        for attributes in passes {
            NSAttributedString(string: item.text, attributes: attributes)
                .draw(with: box, options: [.usesLineFragmentOrigin])
        }
    }

    static func framePath(_ item: Item, _ unit: CGFloat) -> CGPath {
        let r = item.rect
        switch item.tool {
        case .ellipse:
            return CGPath(ellipseIn: r, transform: nil)
        case .roundRect:
            let radius = min(item.lineWidth(unit) * 3, r.width / 2, r.height / 2)
            return CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        default:
            return CGPath(rect: r, transform: nil)
        }
    }

    /// Skitch-like arrow: thin rounded tail widening into a large swept-back head.
    static func arrowPath(from a: CGPoint, to b: CGPoint, width: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 0 else { return path }
        let d = CGPoint(x: (b.x - a.x) / length, y: (b.y - a.y) / length)
        let n = CGPoint(x: -d.y, y: d.x)
        let head = min(width * 4.2, length * 0.6)
        let k = head / (width * 4.2)
        let tail = width * 0.28 * k, neck = width * 0.85 * k, wing = width * 2.1 * k

        func point(_ along: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: a.x + d.x * along + n.x * side, y: a.y + d.y * along + n.y * side)
        }
        path.move(to: point(0, tail))
        path.addLine(to: point(length - head, neck))
        path.addLine(to: point(length - head * 1.12, wing))
        path.addLine(to: b)
        path.addLine(to: point(length - head * 1.12, -wing))
        path.addLine(to: point(length - head, -neck))
        path.addLine(to: point(0, -tail))
        path.addQuadCurve(to: point(0, tail), control: point(-tail * 2, 0))
        path.closeSubpath()
        return path
    }

    // MARK: - Blur

    static func blurRect(_ item: Item, _ base: BaseImage) -> CGRect {
        item.rect.integral.intersection(base.bounds)
    }

    private static func drawBlur(_ item: Item, _ base: BaseImage, in ctx: CGContext) {
        let region = blurRect(item, base)
        guard region.width >= 1, region.height >= 1 else { return }
        let key = "\(region)-\(item.seed)"
        let patch: CGImage
        if let cached = base.blurCache[key] {
            patch = cached
        } else {
            guard let made = blurPatch(base, region, seed: item.seed) else { return }
            if base.blurCache.count > 24 { base.blurCache.removeAll() }
            base.blurCache[key] = made
            patch = made
        }
        ctx.saveGState()
        // Replace the pixels outright: no blending and no partially covered edges.
        ctx.setShouldAntialias(false)
        ctx.setBlendMode(.copy)
        ctx.draw(patch, in: region)
        ctx.restoreGState()
    }

    /// Averages the region into coarse cells, shuffles them, then smooths the result.
    /// Shuffling destroys positions, so the original content cannot be worked back.
    static func blurPatch(_ base: BaseImage, _ region: CGRect, seed: UInt64) -> CGImage? {
        let w = Int(region.width), h = Int(region.height)
        let topLeft = CGRect(x: region.minX, y: base.size.height - region.maxY,
                             width: region.width, height: region.height)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        func context(_ width: Int, _ height: Int) -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                      bytesPerRow: width * 4, space: base.space, bitmapInfo: info)
        }
        guard w > 0, h > 0, let crop = base.cg.cropping(to: topLeft),
              let source = context(w, h), let sourceData = source.data else { return nil }
        source.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))

        let cell = max(8, Int((14 * base.unit).rounded()))
        let nx = (w + cell - 1) / cell, ny = (h + cell - 1) / cell
        let pixels = sourceData.assumingMemoryBound(to: UInt8.self)
        var cells: [SIMD4<UInt8>] = []
        cells.reserveCapacity(nx * ny)
        for cy in 0..<ny {
            for cx in 0..<nx {
                var sum = SIMD4<Int>(repeating: 0)
                var count = 0
                for y in (cy * cell)..<min(h, (cy + 1) * cell) {
                    for x in (cx * cell)..<min(w, (cx + 1) * cell) {
                        let o = (y * w + x) * 4
                        sum &+= SIMD4(Int(pixels[o]), Int(pixels[o + 1]), Int(pixels[o + 2]), Int(pixels[o + 3]))
                        count += 1
                    }
                }
                cells.append(SIMD4<UInt8>(truncatingIfNeeded: sum / SIMD4(repeating: count)))
            }
        }
        var generator = SeededGenerator(state: seed)
        cells.shuffle(using: &generator)

        // One extra ring of repeated cells keeps the smoothing from fading at the edges.
        let gw = nx + 2, gh = ny + 2
        guard let grid = context(gw, gh), let gridData = grid.data else { return nil }
        let out = gridData.assumingMemoryBound(to: UInt8.self)
        for y in 0..<gh {
            for x in 0..<gw {
                let value = cells[min(max(y - 1, 0), ny - 1) * nx + min(max(x - 1, 0), nx - 1)]
                let o = (y * gw + x) * 4
                for channel in 0..<4 { out[o + channel] = value[channel] }
            }
        }
        guard let small = grid.makeImage(), let result = context(w, h) else { return nil }
        result.interpolationQuality = .high
        result.draw(small, in: CGRect(x: -cell, y: h + cell - gh * cell,
                                      width: gw * cell, height: gh * cell))
        return result.makeImage()
    }
}

/// SplitMix64: the same blur looks the same on every redraw and in the copy.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
