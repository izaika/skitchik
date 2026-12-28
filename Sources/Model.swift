import AppKit

enum Tool: Int, CaseIterable {
    case arrow, ellipse, rect, roundRect, text, blur

    var title: String {
        switch self {
        case .arrow: return "Стрелка"
        case .ellipse: return "Эллипс"
        case .rect: return "Прямоугольник"
        case .roundRect: return "Скруглённый прямоугольник"
        case .text: return "Текст"
        case .blur: return "Размытие"
        }
    }
}

enum Ink: Int, CaseIterable {
    case red, yellow, green, blue, black, white

    var title: String {
        ["Красный", "Жёлтый", "Зелёный", "Синий", "Чёрный", "Белый"][rawValue]
    }

    var color: NSColor {
        switch self {
        case .red: return NSColor(srgbRed: 0.93, green: 0.13, blue: 0.24, alpha: 1)
        case .yellow: return NSColor(srgbRed: 1.00, green: 0.80, blue: 0.00, alpha: 1)
        case .green: return NSColor(srgbRed: 0.13, green: 0.66, blue: 0.29, alpha: 1)
        case .blue: return NSColor(srgbRed: 0.04, green: 0.46, blue: 0.98, alpha: 1)
        case .black: return NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        case .white: return NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        }
    }

    /// Contrasting halo, so a mark stays readable on any background.
    var outline: NSColor {
        self == .white
            ? NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.75)
            : NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95)
    }
}

enum Sizes {
    static let factors: [CGFloat] = [0.6, 1.0, 1.5, 2.2, 3.2]
    static let initial = 1
    static func clamp(_ index: Int) -> Int { min(max(index, 0), factors.count - 1) }
}

/// The picture being annotated. Coordinates everywhere are its pixels, origin bottom-left.
final class BaseImage {
    let cg: CGImage
    let dpi: CGFloat
    /// Pixelated patches, keyed by region and seed.
    var blurCache: [String: CGImage] = [:]

    init(cg: CGImage, dpi: CGFloat) {
        self.cg = cg
        self.dpi = dpi > 0 ? dpi : 72
    }

    var size: CGSize { CGSize(width: cg.width, height: cg.height) }
    var bounds: CGRect { CGRect(origin: .zero, size: size) }
    var pixelsPerPoint: CGFloat { max(1, dpi / 72) }
    /// Scale of line widths and fonts: follows Retina density and very large images.
    var unit: CGFloat { max(pixelsPerPoint, max(size.width, size.height) / 1800) }

    /// The source colour space when it can be drawn into, sRGB otherwise.
    lazy var space: CGColorSpace = {
        if let own = cg.colorSpace, own.model == .rgb,
           CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                     space: own, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) != nil {
            return own
        }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }()
}

struct Item: Equatable {
    var tool: Tool
    /// For text this is the top-left corner; for everything else the drag start.
    var start: CGPoint
    var end: CGPoint
    var text = ""
    var ink: Ink
    var size: Int
    var seed = UInt64.random(in: .min ... .max)
    /// Extra font scale of a label, set by dragging its handle.
    var textScale: CGFloat = 1

    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    func moved(dx: CGFloat, dy: CGFloat) -> Item {
        var copy = self
        copy.start = CGPoint(x: start.x + dx, y: start.y + dy)
        copy.end = CGPoint(x: end.x + dx, y: end.y + dy)
        return copy
    }

    func lineWidth(_ unit: CGFloat) -> CGFloat { 6 * unit * Sizes.factors[size] }
    func halo(_ unit: CGFloat) -> CGFloat { max(1.5 * unit, lineWidth(unit) * 0.28) }
    func fontSize(_ unit: CGFloat) -> CGFloat { 24 * unit * Sizes.factors[size] * textScale }
    func font(_ unit: CGFloat) -> NSFont { NSFont.systemFont(ofSize: fontSize(unit), weight: .bold) }

    func textSize(_ unit: CGFloat) -> CGSize {
        let box = NSAttributedString(string: text, attributes: [.font: font(unit)])
            .boundingRect(with: CGSize(width: 100_000, height: 100_000), options: [.usesLineFragmentOrigin])
        return CGSize(width: ceil(box.width) + 2, height: ceil(box.height))
    }

    /// Area the mark occupies, used for the selection frame.
    func bounds(_ unit: CGFloat) -> CGRect {
        switch tool {
        case .text:
            let s = textSize(unit)
            return CGRect(x: start.x, y: start.y - s.height, width: s.width, height: s.height)
        case .arrow:
            return rect.insetBy(dx: -lineWidth(unit) * 2.1, dy: -lineWidth(unit) * 2.1)
        case .ellipse, .rect, .roundRect:
            return rect.insetBy(dx: -lineWidth(unit) / 2, dy: -lineWidth(unit) / 2)
        case .blur:
            return rect
        }
    }

    /// Frames are grabbed by their outline only, so one can draw inside them.
    func hit(_ p: CGPoint, tolerance: CGFloat, unit: CGFloat) -> Bool {
        let width = lineWidth(unit)
        let reach = max(tolerance, width / 2 + halo(unit))
        switch tool {
        case .arrow:
            if distance(p, segment: start, end) <= max(tolerance, width * 1.1) { return true }
            let length = hypot(end.x - start.x, end.y - start.y)
            guard length > 0 else { return false }
            let back = min(width * 2.1, length * 0.3)
            let head = CGPoint(x: end.x - (end.x - start.x) / length * back,
                               y: end.y - (end.y - start.y) / length * back)
            return hypot(p.x - head.x, p.y - head.y) <= width * 2.1
        case .rect, .roundRect:
            let inner = rect.width > 2 * reach && rect.height > 2 * reach
                && rect.insetBy(dx: reach, dy: reach).contains(p)
            return rect.insetBy(dx: -reach, dy: -reach).contains(p) && !inner
        case .ellipse:
            let rx = rect.width / 2, ry = rect.height / 2
            guard rx > 0, ry > 0 else { return false }
            let d = hypot((p.x - rect.midX) / rx, (p.y - rect.midY) / ry)
            return abs(d - 1) * min(rx, ry) <= reach
        case .text:
            return bounds(unit).insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        case .blur:
            return rect.contains(p)
        }
    }
}

/// A point that can be dragged to reshape a mark.
enum Handle: Equatable {
    case tail, tip
    /// Which sides of a frame move: -1 is the left or lower one, 1 the right or upper one, 0 neither.
    case side(x: Int, y: Int)
    case textCorner
}

extension Item {
    func handles(_ unit: CGFloat) -> [(handle: Handle, point: CGPoint)] {
        switch tool {
        case .arrow:
            return [(.tail, start), (.tip, end)]
        case .text:
            let box = bounds(unit)
            return [(.textCorner, CGPoint(x: box.maxX, y: box.minY))]
        case .ellipse, .rect, .roundRect, .blur:
            let xs = [rect.minX, rect.midX, rect.maxX], ys = [rect.minY, rect.midY, rect.maxY]
            var result: [(handle: Handle, point: CGPoint)] = []
            for x in -1...1 {
                for y in -1...1 where x != 0 || y != 0 {
                    result.append((.side(x: x, y: y), CGPoint(x: xs[x + 1], y: ys[y + 1])))
                }
            }
            return result
        }
    }

    /// The mark with one handle dragged to `p`. Call it on the mark as it was when the drag
    /// began, so that a side can be pulled past the opposite one and back.
    func reshaped(_ handle: Handle, to p: CGPoint, unit: CGFloat, square: Bool, limit: CGSize) -> Item {
        var result = self
        switch handle {
        case .tail:
            result.start = p
        case .tip:
            result.end = p
        case .side(let x, let y):
            var q = p
            if square, x != 0, y != 0 {
                let anchor = CGPoint(x: x < 0 ? rect.maxX : rect.minX, y: y < 0 ? rect.maxY : rect.minY)
                q = squareCorner(from: anchor, to: p, limit: limit)
            }
            result.start = CGPoint(x: x < 0 ? q.x : rect.minX, y: y < 0 ? q.y : rect.minY)
            result.end = CGPoint(x: x > 0 ? q.x : rect.maxX, y: y > 0 ? q.y : rect.maxY)
        case .textCorner:
            // How far along the label's diagonal the pointer is, from its fixed top-left corner.
            let box = bounds(unit)
            let ratio = ((p.x - box.minX) * box.width + (box.maxY - p.y) * box.height)
                / (box.width * box.width + box.height * box.height)
            let step = 24 * Sizes.factors[size]
            result.textScale = min(max(textScale * ratio, 8 / step), 240 / step)
        }
        return result
    }
}

/// The corner that makes a square (or circle) of the longer side, without leaving the picture.
func squareCorner(from anchor: CGPoint, to p: CGPoint, limit: CGSize) -> CGPoint {
    let dx = p.x - anchor.x, dy = p.y - anchor.y
    let roomX = dx < 0 ? anchor.x : limit.width - anchor.x
    let roomY = dy < 0 ? anchor.y : limit.height - anchor.y
    let side = min(max(abs(dx), abs(dy)), roomX, roomY)
    return CGPoint(x: anchor.x + (dx < 0 ? -side : side), y: anchor.y + (dy < 0 ? -side : side))
}

private func distance(_ p: CGPoint, segment a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y
    let squared = dx * dx + dy * dy
    let t = squared == 0 ? 0 : min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / squared))
    return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
}

struct Snapshot {
    var base: BaseImage
    var items: [Item]
}

/// Undo history made of whole snapshots; images are shared by reference.
struct History {
    private(set) var present: Snapshot?
    private var past: [Snapshot] = []
    private var future: [Snapshot] = []

    var items: [Item] { present?.items ?? [] }
    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    mutating func load(_ base: BaseImage) {
        push(Snapshot(base: base, items: []))
    }

    mutating func apply(_ items: [Item]) {
        guard let now = present, now.items != items else { return }
        push(Snapshot(base: now.base, items: items))
    }

    @discardableResult
    mutating func undo() -> Bool {
        guard let previous = past.popLast(), let now = present else { return false }
        future.append(now)
        present = previous
        return true
    }

    @discardableResult
    mutating func redo() -> Bool {
        guard let next = future.popLast(), let now = present else { return false }
        past.append(now)
        present = next
        return true
    }

    private mutating func push(_ snapshot: Snapshot) {
        if let now = present { past.append(now) }
        present = snapshot
        future.removeAll()
    }
}
