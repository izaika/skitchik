import AppKit

/// Text editor laid over the picture while a label is being typed.
final class AnnotationTextView: NSTextView {
    weak var canvas: CanvasView?
    let ownUndo = UndoManager()

    /// ⌘C with nothing selected means "copy the picture".
    override func copy(_ sender: Any?) {
        if selectedRange().length > 0 { super.copy(sender) } else { canvas?.copy(sender) }
    }

    @objc func undo(_ sender: Any?) { ownUndo.undo() }
    @objc func redo(_ sender: Any?) { ownUndo.redo() }
}

final class CanvasView: NSView, NSTextViewDelegate {
    static let padding: CGFloat = 16

    private enum Drag {
        case drawing(Item)
        case moving(index: Int, original: Item, from: CGPoint, current: Item)
        /// `offset` keeps the handle from jumping to the exact spot that was clicked.
        case reshaping(index: Int, original: Item, handle: Handle, offset: CGVector, current: Item)
    }

    var pasteboard = NSPasteboard.general
    var onStateChange: (() -> Void)?
    var onCopied: (() -> Void)?
    var onPasted: (() -> Void)?

    private let defaults: UserDefaults
    private(set) var history = History()
    private(set) var tool: Tool = .arrow
    private(set) var ink: Ink
    private(set) var size: Int
    private(set) var selection: Int?
    private var drag: Drag?

    private(set) var editor: AnnotationTextView?
    private var editing = Item(tool: .text, start: .zero, end: .zero, ink: .red, size: Sizes.initial)
    private var editingIndex: Int?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        ink = Ink(rawValue: defaults.integer(forKey: "ink")) ?? .red
        size = Sizes.clamp(defaults.object(forKey: "size") as? Int ?? Sizes.initial)
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Geometry

    /// View points per image pixel: natural size, shrunk to fit, never enlarged.
    var scale: CGFloat {
        guard let base = history.present?.base else { return 1 }
        let fit = min((bounds.width - 2 * Self.padding) / base.size.width,
                      (bounds.height - 2 * Self.padding) / base.size.height)
        return max(0.01, min(1 / base.pixelsPerPoint, fit))
    }

    var imageRect: CGRect {
        guard let base = history.present?.base else { return .zero }
        let w = base.size.width * scale, h = base.size.height * scale
        return CGRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(),
                      width: w, height: h)
    }

    func viewPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: imageRect.minX + p.x * scale, y: imageRect.minY + p.y * scale)
    }

    private func imagePoint(_ event: NSEvent, clamped: Bool = true) -> CGPoint {
        let v = convert(event.locationInWindow, from: nil)
        var p = CGPoint(x: (v.x - imageRect.minX) / scale, y: (v.y - imageRect.minY) / scale)
        if clamped, let base = history.present?.base {
            p.x = min(max(p.x, 0), base.size.width)
            p.y = min(max(p.y, 0), base.size.height)
        }
        return p
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutEditor()
        needsDisplay = true
    }

    // MARK: - Drawing

    /// Marks as they look right now, including an unfinished drag.
    private var visibleItems: [Item] {
        var items = history.items
        switch drag {
        case .drawing(let item): items.append(item)
        case .moving(let index, _, _, let current), .reshaping(let index, _, _, _, let current):
            items[index] = current
        case nil: break
        }
        if editor != nil, let index = editingIndex { items.remove(at: index) }
        return items
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        guard let base = history.present?.base, let ctx = NSGraphicsContext.current?.cgContext else {
            drawHint()
            return
        }
        ctx.saveGState()
        ctx.translateBy(x: imageRect.minX, y: imageRect.minY)
        ctx.scaleBy(x: scale, y: scale)
        ctx.clip(to: base.bounds)
        Renderer.draw(base, visibleItems, in: ctx)
        ctx.restoreGState()
        drawSelection(base)
    }

    private func drawSelection(_ base: BaseImage) {
        guard let index = selection, editor == nil else { return }
        let items = visibleItems
        guard items.indices.contains(index) else { return }
        let item = items[index]
        // A dashed box only where the handles alone do not show what is selected.
        if [.ellipse, .blur, .text].contains(item.tool) {
            let box = item.bounds(base.unit)
            let frame = CGRect(origin: viewPoint(box.origin),
                               size: CGSize(width: box.width * scale, height: box.height * scale))
            for (color, phase) in [(NSColor.white, CGFloat(0)), (NSColor.controlAccentColor, CGFloat(4))] {
                let path = NSBezierPath(rect: frame)
                path.lineWidth = 1.5
                path.setLineDash([4, 4], count: 2, phase: phase)
                color.setStroke()
                path.stroke()
            }
        }
        for (_, center) in handlePoints() {
            let dot = NSBezierPath(ovalIn: CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10))
            NSColor.white.setFill()
            dot.fill()
            dot.lineWidth = 2
            NSColor.controlAccentColor.setStroke()
            dot.stroke()
        }
    }

    /// Handles of the selected mark, in view coordinates.
    func handlePoints() -> [(handle: Handle, point: CGPoint)] {
        guard editor == nil, let base = history.present?.base, let index = selection,
              visibleItems.indices.contains(index) else { return [] }
        let item = visibleItems[index]
        // A small frame has no room for the handles in the middle of its sides.
        let roomX = item.rect.width * scale >= 36, roomY = item.rect.height * scale >= 36
        return item.handles(base.unit).compactMap { entry in
            if case .side(let x, let y) = entry.handle, (x == 0 && !roomX) || (y == 0 && !roomY) { return nil }
            return (entry.handle, viewPoint(entry.point))
        }
    }

    private func handle(at viewLocation: CGPoint) -> (handle: Handle, point: CGPoint)? {
        func gap(_ p: CGPoint) -> CGFloat { hypot(p.x - viewLocation.x, p.y - viewLocation.y) }
        guard let nearest = handlePoints().min(by: { gap($0.point) < gap($1.point) }),
              gap(nearest.point) <= 9 else { return nil }
        return nearest
    }

    private func drawHint() {
        var text = "Copy a screenshot (⌘⇧4) and press ⌘V"
        if !Clipboard.mayReadUnprompted(pasteboard) {
            text += "\n\nTo have it inserted by itself:\nSystem Settings → Privacy & Security →\n"
                + "Paste from Other Apps → Skitchik → Allow"
        }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 15),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: style,
        ])
        let height = string.boundingRect(with: bounds.size, options: [.usesLineFragmentOrigin]).height
        string.draw(with: CGRect(x: 0, y: (bounds.height - height) / 2, width: bounds.width, height: height),
                    options: [.usesLineFragmentOrigin])
    }

    // MARK: - State

    func load(_ base: BaseImage) {
        commitText()
        history.load(base)
        selection = nil
        drag = nil
        changed()
    }

    private func changed() {
        if let index = selection, !history.items.indices.contains(index) { selection = nil }
        needsDisplay = true
        onStateChange?()
    }

    func setTool(_ newTool: Tool) {
        commitText()
        tool = newTool
        selection = nil
        changed()
    }

    func setInk(_ newInk: Ink) {
        ink = newInk
        defaults.set(newInk.rawValue, forKey: "ink")
        restyle { $0.ink = newInk }
    }

    func changeSize(by step: Int) {
        let current = editor != nil ? editing.size : selection.map { history.items[$0].size } ?? size
        size = Sizes.clamp(current + step)
        defaults.set(size, forKey: "size")
        let newSize = size
        restyle { $0.size = newSize }
    }

    /// Applies a style to the label being typed, or else to the selected mark.
    private func restyle(_ change: (inout Item) -> Void) {
        if editor != nil {
            change(&editing)
            styleEditor()
        } else if let index = selection {
            var items = history.items
            change(&items[index])
            history.apply(items)
        }
        changed()
    }

    // MARK: - Menu actions

    @objc func copy(_ sender: Any?) {
        commitText()
        guard let now = history.present, let image = Renderer.flatten(now.base, now.items),
              Clipboard.write(image, dpi: now.base.dpi, to: pasteboard) else {
            NSSound.beep()
            return
        }
        onCopied?()
    }

    /// Reading in response to ⌘V is always permitted by macOS.
    @objc func paste(_ sender: Any?) {
        guard let image = Clipboard.read(pasteboard) else {
            NSSound.beep()
            return
        }
        load(image)
        onPasted?()
    }

    @objc func undo(_ sender: Any?) {
        if let editor { return editor.undo(sender) }
        history.undo()
        selection = nil
        changed()
    }

    @objc func redo(_ sender: Any?) {
        if let editor { return editor.redo(sender) }
        history.redo()
        selection = nil
        changed()
    }

    @objc func delete(_ sender: Any?) {
        guard let index = selection else { return }
        var items = history.items
        items.remove(at: index)
        selection = nil
        history.apply(items)
        changed()
    }

    @objc func bigger(_ sender: Any?) { changeSize(by: 1) }
    @objc func smaller(_ sender: Any?) { changeSize(by: -1) }

    // MARK: - Keyboard

    /// Physical key codes, so digits work in every keyboard layout.
    private static let toolKeys: [UInt16: Tool] = [
        18: .arrow, 19: .ellipse, 20: .rect, 21: .roundRect, 23: .text, 22: .blur,
        83: .arrow, 84: .ellipse, 85: .rect, 86: .roundRect, 87: .text, 88: .blur,
    ]

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if let picked = Self.toolKeys[event.keyCode] { return setTool(picked) }
            switch event.keyCode {
            case 51, 117: return delete(nil)
            case 48: return setInk(Ink(rawValue: (ink.rawValue + 1) % Ink.allCases.count) ?? .red)
            case 53:
                selection = nil
                return changed()
            default: break
            }
        }
        super.keyDown(with: event)
    }

    // MARK: - Mouse

    private func hitIndex(_ p: CGPoint) -> Int? {
        guard let base = history.present?.base else { return nil }
        let items = history.items
        let tolerance = 8 / scale
        // Marks are drawn above blurs, so they are picked first.
        let marks = items.indices.reversed().filter { items[$0].tool != .blur }
        // A blur is grabbed only with the blur tool or once selected; otherwise one could not
        // start an arrow on top of it.
        let blurs = items.indices.reversed().filter { items[$0].tool == .blur && (tool == .blur || selection == $0) }
        return (marks + blurs).first { items[$0].hit(p, tolerance: tolerance, unit: base.unit) }
    }

    override func mouseDown(with event: NSEvent) {
        guard let base = history.present?.base else { return }
        window?.makeFirstResponder(self)
        if editor != nil {
            commitText()
            // With the text tool a click elsewhere just finishes the label.
            if tool == .text { return }
        }
        let p = imagePoint(event)
        // Handles of the selected mark win over everything underneath them.
        if let index = selection, let grabbed = handle(at: convert(event.locationInWindow, from: nil)) {
            let original = history.items[index]
            let click = imagePoint(event, clamped: false)
            let offset = CGVector(dx: (grabbed.point.x - imageRect.minX) / scale - click.x,
                                  dy: (grabbed.point.y - imageRect.minY) / scale - click.y)
            drag = .reshaping(index: index, original: original, handle: grabbed.handle,
                              offset: offset, current: original)
        } else if let index = hitIndex(p) {
            selection = index
            let item = history.items[index]
            if item.tool == .text && event.clickCount == 2 {
                beginEditing(item, at: index)
            } else {
                drag = .moving(index: index, original: item, from: imagePoint(event, clamped: false), current: item)
            }
        } else {
            selection = nil
            if tool == .text {
                var item = Item(tool: .text, start: p, end: p, ink: ink, size: size)
                // Centre the first line on the click.
                item.start.y += item.fontSize(base.unit) * 0.6
                item.end = item.start
                beginEditing(item, at: nil)
            } else {
                drag = .drawing(Item(tool: tool, start: p, end: p, ink: ink, size: size))
            }
        }
        changed()
    }

    override func mouseDragged(with event: NSEvent) {
        switch drag {
        case .drawing(var item):
            var end = imagePoint(event)
            if event.modifierFlags.contains(.shift), [.ellipse, .rect, .roundRect].contains(item.tool),
               let base = history.present?.base {
                end = squareCorner(from: item.start, to: end, limit: base.size)
            }
            item.end = end
            drag = .drawing(item)
        case .moving(let index, let original, let from, _):
            let p = imagePoint(event, clamped: false)
            let current = original.moved(dx: p.x - from.x, dy: p.y - from.y)
            drag = .moving(index: index, original: original, from: from, current: current)
        case .reshaping(let index, let original, let handle, let offset, _):
            guard let base = history.present?.base else { return }
            var p = imagePoint(event, clamped: false)
            p.x += offset.dx
            p.y += offset.dy
            // A label may grow past the edge; shapes stay inside the picture.
            if handle != .textCorner {
                p.x = min(max(p.x, 0), base.size.width)
                p.y = min(max(p.y, 0), base.size.height)
            }
            let current = original.reshaped(handle, to: p, unit: base.unit,
                                            square: event.modifierFlags.contains(.shift), limit: base.size)
            drag = .reshaping(index: index, original: original, handle: handle, offset: offset, current: current)
        case nil:
            return
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        var items = history.items
        // Accidental clicks, and shapes squeezed to nothing, would leave invisible marks.
        func visible(_ item: Item) -> Bool {
            item.tool == .text || max(item.rect.width, item.rect.height) * scale >= 6
        }
        switch drag {
        case .drawing(let item):
            if visible(item) {
                items.append(item)
                selection = items.count - 1
                history.apply(items)
            }
        case .moving(let index, _, _, let current), .reshaping(let index, _, _, _, let current):
            if visible(current) {
                items[index] = current
                history.apply(items)
            }
        case nil:
            break
        }
        drag = nil
        changed()
    }

    // MARK: - Text

    private func beginEditing(_ item: Item, at index: Int?) {
        editing = item
        editingIndex = index
        drag = nil
        let view = AnnotationTextView(frame: NSRect(x: 0, y: 0, width: 40, height: 20))
        view.canvas = self
        view.delegate = self
        view.isRichText = false
        view.allowsUndo = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.size = NSSize(width: 100_000, height: 100_000)
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.string = item.text
        editor = view
        addSubview(view)
        styleEditor()
        view.setSelectedRange(NSRange(location: (item.text as NSString).length, length: 0))
        window?.makeFirstResponder(view)
    }

    private func styleEditor() {
        guard let view = editor, let base = history.present?.base else { return }
        let font = NSFont.systemFont(ofSize: editing.fontSize(base.unit) * scale, weight: .bold)
        view.font = font
        view.textColor = editing.ink.color
        view.insertionPointColor = editing.ink.color
        view.typingAttributes = [.font: font, .foregroundColor: editing.ink.color]
        view.drawsBackground = true
        view.backgroundColor = editing.ink.outline.withAlphaComponent(0.85)
        layoutEditor()
    }

    private func layoutEditor() {
        guard let view = editor, let layout = view.layoutManager, let container = view.textContainer,
              let font = view.font else { return }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        let line = layout.defaultLineHeight(for: font)
        let width = ceil(used.width) + font.pointSize * 0.4
        let height = ceil(max(used.height, line))
        let topLeft = viewPoint(editing.start)
        view.frame = NSRect(x: topLeft.x, y: topLeft.y - height, width: width, height: height)
    }

    func commitText() {
        guard let view = editor else { return }
        let text = view.string.trimmingCharacters(in: .whitespacesAndNewlines)
        editor = nil
        view.ownUndo.removeAllActions()
        view.delegate = nil
        window?.makeFirstResponder(self)
        view.removeFromSuperview()

        var items = history.items
        editing.text = text
        if let index = editingIndex {
            if text.isEmpty {
                items.remove(at: index)
                selection = nil
            } else {
                items[index] = editing
                selection = index
            }
        } else if !text.isEmpty {
            items.append(editing)
            selection = items.count - 1
        }
        editingIndex = nil
        history.apply(items)
        changed()
    }

    func textDidChange(_ notification: Notification) { layoutEditor() }

    func undoManager(for view: NSTextView) -> UndoManager? { (view as? AnnotationTextView)?.ownUndo }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                textView.insertNewlineIgnoringFieldEditor(nil)
            } else {
                commitText()
            }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            commitText()
            return true
        case #selector(NSResponder.insertTab(_:)):
            setInk(Ink(rawValue: (editing.ink.rawValue + 1) % Ink.allCases.count) ?? .red)
            return true
        default:
            return false
        }
    }
}
