// Checks without showing anything on screen: ./build.sh test
// Uses private pasteboards only, so the real clipboard is left alone.
import AppKit
import ImageIO

var failures = 0
var passed = 0
func check(_ condition: Bool, _ name: String) {
    if condition { passed += 1 } else {
        failures += 1
        print("FAIL: \(name)")
    }
}

_ = NSApplication.shared
let outputDirectory = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "build"
let p3 = CGColorSpace(name: CGColorSpace.displayP3)!

// MARK: - Helpers

func makeContext(_ w: Int, _ h: Int, _ space: CGColorSpace = p3) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
}

func grayBase(_ w: Int = 800, _ h: Int = 500, dpi: CGFloat = 72) -> BaseImage {
    let ctx = makeContext(w, h)
    ctx.setFillColor(CGColor(colorSpace: p3, components: [0.5, 0.5, 0.5, 1])!)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return BaseImage(cg: ctx.makeImage()!, dpi: dpi)
}

/// Pure black and white noise: any surviving source pixel is easy to spot.
func noiseBase(_ w: Int, _ h: Int, dpi: CGFloat) -> BaseImage {
    let ctx = makeContext(w, h)
    let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
    var generator = SeededGenerator(state: 7)
    for i in 0..<(w * h) {
        let v: UInt8 = generator.next() & 1 == 0 ? 0 : 255
        data[i * 4] = v
        data[i * 4 + 1] = v
        data[i * 4 + 2] = v
        data[i * 4 + 3] = 255
    }
    return BaseImage(cg: ctx.makeImage()!, dpi: dpi)
}

/// RGBA bytes, first row is the top of the picture.
func pixels(_ image: CGImage) -> [UInt8] {
    let ctx = makeContext(image.width, image.height, image.colorSpace ?? p3)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let data = ctx.data!.assumingMemoryBound(to: UInt8.self)
    return Array(UnsafeBufferPointer(start: data, count: image.width * image.height * 4))
}

/// Box of changed pixels in image coordinates (origin bottom-left), and their number.
func difference(_ a: CGImage, _ b: CGImage) -> (box: CGRect, count: Int) {
    let pa = pixels(a), pb = pixels(b)
    var minX = a.width, minY = a.height, maxX = -1, maxY = -1, count = 0
    for y in 0..<a.height {
        for x in 0..<a.width {
            let o = (y * a.width + x) * 4
            if pa[o] != pb[o] || pa[o + 1] != pb[o + 1] || pa[o + 2] != pb[o + 2] {
                count += 1
                let up = a.height - 1 - y
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, up); maxY = max(maxY, up)
            }
        }
    }
    if count == 0 { return (.null, 0) }
    return (CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1), count)
}

func changedAt(_ a: CGImage, _ b: CGImage, _ x: Int, _ y: Int) -> Bool {
    let o = ((a.height - 1 - y) * a.width + x) * 4
    let pa = pixels(a), pb = pixels(b)
    return pa[o] != pb[o] || pa[o + 1] != pb[o + 1] || pa[o + 2] != pb[o + 2]
}

func item(_ tool: Tool, _ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), ink: Ink = .red,
          size: Int = Sizes.initial, text: String = "") -> Item {
    Item(tool: tool, start: CGPoint(x: a.0, y: a.1), end: CGPoint(x: b.0, y: b.1), text: text, ink: ink, size: size)
}

func savePNG(_ image: CGImage, _ name: String) {
    let data = Clipboard.encode(image, dpi: 72, as: .png)!
    try! data.write(to: URL(fileURLWithPath: "\(outputDirectory)/\(name)"))
}

// MARK: - Clipboard keeps pixels, size, DPI and color profile

for dpi in [CGFloat(72), 144] {
    let board = NSPasteboard.withUniqueName()
    let source = noiseBase(321, 201, dpi: dpi)
    check(Clipboard.write(source.cg, dpi: dpi, to: board), "write at \(dpi) dpi")
    check(Clipboard.hasImage(board), "image type is visible")
    let back = Clipboard.read(board)
    check(back?.size == source.size, "pixel size survives at \(dpi) dpi")
    check(abs((back?.dpi ?? 0) - dpi) < 0.5, "DPI \(dpi) survives, got \(back?.dpi ?? 0)")
    check(back?.cg.colorSpace?.name == p3.name || back?.cg.colorSpace?.copyICCData() == p3.copyICCData(),
          "Display P3 profile survives")
    check(back.map { difference($0.cg, source.cg).count == 0 } ?? false, "pixels survive")
    let flat = Renderer.flatten(source, [])!
    check(difference(flat, source.cg).count == 0, "flatten without marks changes nothing")
    check(flat.colorSpace?.copyICCData() == p3.copyICCData(), "flatten keeps the profile")
    board.releaseGlobally()
}

do {
    let board = NSPasteboard.withUniqueName()
    board.clearContents()
    board.setString("just text", forType: .string)
    check(!Clipboard.hasImage(board) && Clipboard.read(board) == nil, "text is not an image")

    // A file copied in Finder: the file itself must win over its icon.
    let path = "\(outputDirectory)/copied-file.png"
    try! Clipboard.encode(grayBase(123, 45).cg, dpi: 72, as: .png)!.write(to: URL(fileURLWithPath: path))
    board.clearContents()
    board.writeObjects([URL(fileURLWithPath: path).absoluteURL as NSURL])
    check(Clipboard.read(board)?.size == CGSize(width: 123, height: 45), "copied image file opens")
    board.releaseGlobally()
}

// MARK: - Every tool changes what it should, and nothing else

let plain = grayBase()
let samples: [Item] = [
    item(.arrow, (100, 100), (400, 300)),
    item(.ellipse, (100, 100), (300, 250), ink: .blue),
    item(.rect, (100, 100), (300, 250), ink: .green),
    item(.roundRect, (100, 100), (300, 250), ink: .yellow),
    item(.text, (100, 300), (100, 300), ink: .white, text: "Привет, Żółć\nsecond line"),  // non-Latin glyphs on purpose
]
for sample in samples {
    let out = Renderer.flatten(plain, [sample])!
    let diff = difference(out, plain.cg)
    let allowed = sample.bounds(plain.unit).insetBy(dx: -sample.halo(plain.unit) * 2 - 4,
                                                    dy: -sample.halo(plain.unit) * 2 - 4)
    check(diff.count > 100, "\(sample.tool) draws something")
    check(allowed.contains(diff.box), "\(sample.tool) stays in its area: \(diff.box) within \(allowed)")
}
do {
    let rect = Renderer.flatten(plain, [samples[2]])!
    let round = Renderer.flatten(plain, [samples[3]])!
    let oval = Renderer.flatten(plain, [samples[1]])!
    check(changedAt(rect, plain.cg, 100, 100), "sharp rectangle paints its corner")
    check(!changedAt(round, plain.cg, 101, 101), "rounded rectangle leaves the corner")
    check(!changedAt(oval, plain.cg, 101, 101), "ellipse leaves the corner")
    for (name, image) in [("rect", rect), ("round", round), ("oval", oval)] {
        check(!changedAt(image, plain.cg, 200, 175), "\(name) is hollow")
    }
}

// MARK: - Blur leaves no source pixels

for dpi in [CGFloat(72), 144] {
    let noise = noiseBase(600, 300, dpi: dpi)
    let blur = item(.blur, (100.4, 80.7), (400.2, 140.1))
    let out = Renderer.flatten(noise, [blur])!
    let region = Renderer.blurRect(blur, noise)
    let diff = difference(out, noise.cg)
    check(region.contains(diff.box), "blur stays in its region")
    let a = pixels(out), b = pixels(noise.cg)
    var same = 0, pure = 0, total = 0
    for y in Int(region.minY)..<Int(region.maxY) {
        for x in Int(region.minX)..<Int(region.maxX) {
            let o = ((noise.cg.height - 1 - y) * noise.cg.width + x) * 4
            total += 1
            if a[o] == b[o] { same += 1 }
            if a[o] == 0 || a[o] == 255 { pure += 1 }
        }
    }
    check(same == 0 && pure == 0, "no source pixel under the blur: \(same) equal, \(pure) pure of \(total)")
    check(difference(out, Renderer.flatten(noise, [blur])!).count == 0, "blur is stable between redraws")
    let withArrow = Renderer.flatten(noise, [item(.arrow, (120, 100), (380, 120)), blur])!
    check(difference(withArrow, out).count > 100, "a mark stays visible above a blur")
}
do {
    // Tiny and edge-hugging regions must not crash.
    let noise = noiseBase(40, 30, dpi: 72)
    for blur in [item(.blur, (0, 0), (1, 1)), item(.blur, (39, 29), (40, 30)), item(.blur, (0, 0), (40, 30))] {
        check(Renderer.flatten(noise, [blur]) != nil, "blur of \(blur.rect)")
    }
}

// MARK: - Window layout

do {
    let resized = AppController(pasteboard: NSPasteboard.withUniqueName(),
                                defaults: UserDefaults(suiteName: "local.skitchik.tests")!)
    for size in [NSSize(width: 1400, height: 900), AppController.minimumSize] {
        resized.window.setContentSize(size)
        let content = resized.window.contentView!
        content.layoutSubtreeIfNeeded()
        let bar = content.subviews.first { $0 is NSStackView }!
        check(bar.frame.maxY == size.height && bar.frame.width == size.width, "toolbar stays on top: \(bar.frame)")
        check(resized.canvas.frame.maxY == bar.frame.minY && resized.canvas.frame.width == size.width,
              "picture never sits under the toolbar: \(resized.canvas.frame)")
        for view in (bar as! NSStackView).views {
            check(bar.bounds.contains(view.frame) || view.frame.width == 0, "control fits the bar: \(view.frame)")
            for control in [view] + view.subviews where control is NSControl {
                check(control.frame.width + 0.5 >= control.intrinsicContentSize.width,
                      "control is not squeezed: \(type(of: control)) \(control.frame.width) "
                        + "of \(control.intrinsicContentSize.width)")
            }
        }
    }
}

// MARK: - History

do {
    var history = History()
    let first = grayBase(), second = grayBase(10, 10)
    history.load(first)
    check(!history.undo(), "nothing to undo after the first picture")
    history.apply([samples[0]])
    history.apply([samples[0]])
    history.apply([samples[0], samples[1]])
    history.undo()
    check(history.items == [samples[0]], "undo removes one mark, repeated apply is ignored")
    history.redo()
    check(history.items.count == 2, "redo brings it back")
    history.load(second)
    check(history.items.isEmpty && history.present?.base === second, "new picture starts clean")
    history.undo()
    check(history.items.count == 2 && history.present?.base === first, "undo returns the old picture")
}

// MARK: - Mouse and keyboard on the real view

let board = NSPasteboard.withUniqueName()
let suite = "local.skitchik.tests"
let defaults = UserDefaults(suiteName: suite)!
defaults.removePersistentDomain(forName: suite)
let controller = AppController(pasteboard: board, defaults: defaults)
let canvas = controller.canvas
var copied = 0
canvas.onCopied = { copied += 1 }
let screenshot = grayBase()
canvas.load(screenshot)
controller.window.setContentSize(NSSize(width: 900, height: 600))
controller.window.contentView?.layoutSubtreeIfNeeded()
check(canvas.scale == 1, "small picture is shown at natural size, scale \(canvas.scale)")

func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat,
           _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
    let location = canvas.convert(canvas.viewPoint(CGPoint(x: x, y: y)), to: nil)
    return NSEvent.mouseEvent(with: type, location: location, modifierFlags: flags, timestamp: 0,
                              windowNumber: controller.window.windowNumber, context: nil,
                              eventNumber: 0, clickCount: clicks, pressure: 1)!
}
func drag(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), _ flags: NSEvent.ModifierFlags = []) {
    canvas.mouseDown(with: mouse(.leftMouseDown, a.0, a.1, flags))
    canvas.mouseDragged(with: mouse(.leftMouseDragged, b.0, b.1, flags))
    canvas.mouseUp(with: mouse(.leftMouseUp, b.0, b.1, flags))
}
func click(_ x: CGFloat, _ y: CGFloat, count: Int = 1) {
    canvas.mouseDown(with: mouse(.leftMouseDown, x, y, clicks: count))
    canvas.mouseUp(with: mouse(.leftMouseUp, x, y, clicks: count))
}
func key(_ code: UInt16) {
    canvas.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: controller.window.windowNumber, context: nil,
                                          characters: "", charactersIgnoringModifiers: "",
                                          isARepeat: false, keyCode: code)!)
}
var items: [Item] { canvas.history.items }
func near(_ a: CGPoint, _ x: CGFloat, _ y: CGFloat) -> Bool { abs(a.x - x) < 1.5 && abs(a.y - y) < 1.5 }

check(canvas.tool == .arrow, "arrow is selected on launch")
click(400, 250)
check(items.isEmpty, "a click alone draws nothing")
drag((50, 50), (200, 150))
check(items.count == 1 && items[0].tool == .arrow && near(items[0].start, 50, 50) && near(items[0].end, 200, 150),
      "dragging draws an arrow")

key(20)
check(canvas.tool == .rect, "key 3 picks the rectangle")
drag((500, 100), (700, 300))
check(items.count == 2 && items[1].tool == .rect && canvas.selection == 1, "rectangle drawn and selected")

drag((550, 150), (650, 250))
check(items.count == 3, "dragging inside a frame draws instead of moving it")
canvas.undo(nil)

drag((500, 200), (530, 220))
check(items.count == 2 && near(items[1].start, 530, 120) && near(items[1].end, 730, 320),
      "dragging the outline moves the frame: \(items[1].rect)")

key(19)
drag((100, 300), (220, 340), .shift)
check(items.last?.tool == .ellipse && abs(items.last!.rect.width - items.last!.rect.height) < 0.5
        && abs(items.last!.rect.width - 120) < 1.5, "shift makes a circle")
drag((760, 100), (900, 400), .shift)
check(items.last!.rect.maxX <= 800.5 && abs(items.last!.rect.width - items.last!.rect.height) < 0.5,
      "circle stays round at the edge of the picture")
key(21)
check(canvas.tool == .roundRect, "key 4 picks the rounded rectangle")
drag((300, 350), (420, 450))
check(items.count == 5 && items[4].tool == .roundRect, "rounded rectangle drawn")

key(51)
check(items.count == 4, "Delete removes the selected mark")
canvas.undo(nil)
check(items.count == 5, "undo restores it")
canvas.redo(nil)
check(items.count == 4, "redo removes it again")

key(23)
click(150, 450)
check(canvas.tool == .text && canvas.editor != nil, "text tool opens an editor")
canvas.editor?.insertText("Look here", replacementRange: NSRange(location: NSNotFound, length: 0))
_ = canvas.textView(canvas.editor!, doCommandBy: #selector(NSResponder.insertNewline(_:)))
check(canvas.editor == nil && items.count == 5 && items[4].text == "Look here", "Enter finishes the label")

click(170, 450, count: 2)
check(canvas.editor?.string == "Look here", "double click edits the label")
canvas.editor?.insertText("!", replacementRange: NSRange(location: NSNotFound, length: 0))
click(700, 450)
check(canvas.editor == nil && items.count == 5 && items[4].text == "Look here!",
      "click elsewhere finishes, without starting a new label")

click(700, 450)
canvas.commitText()
check(items.count == 5, "an empty label is dropped")

click(170, 450)
canvas.setInk(.blue)
check(canvas.selection == 4 && items[4].ink == .blue, "color applies to the selected mark")
canvas.changeSize(by: 1)
check(items[4].size == Sizes.initial + 1, "size applies to the selected mark")
for _ in 0..<10 { canvas.changeSize(by: 1) }
check(items[4].size == Sizes.factors.count - 1, "size is capped")
canvas.changeSize(by: -3)
check(defaults.integer(forKey: "ink") == Ink.blue.rawValue && defaults.object(forKey: "size") != nil,
      "color and size are remembered")
key(48)
check(canvas.ink == .black, "Tab goes to the next color")

key(22)
drag((550, 380), (720, 440))
check(items.last?.tool == .blur, "key 6 blurs a region")
let blurred = items.last!.rect
key(18)
drag((600, 400), (680, 420))
check(items.last?.tool == .arrow && items[items.count - 2].rect == blurred,
      "an arrow can start on top of a blur")
canvas.undo(nil)
key(22)
drag((600, 400), (610, 405))
check(items.last?.tool == .blur && abs(items.last!.rect.minX - blurred.minX - 10) < 1.5,
      "the blur tool grabs and moves a blur")

// Copy: the picture with marks lands on the pasteboard.
canvas.copy(nil)
check(copied == 1, "copy reports success, so the app can quit")
let result = Clipboard.read(board)
check(result?.size == screenshot.size && difference(result!.cg, screenshot.cg).count > 1000,
      "copied picture has the marks")

key(23)
click(300, 60)
canvas.editor?.insertText("before copying", replacementRange: NSRange(location: NSNotFound, length: 0))
let before = items.count
canvas.editor?.copy(nil)
check(copied == 2 && canvas.editor == nil && items.count == before + 1,
      "⌘C while typing keeps the label and copies the picture")

for action in ["copy:", "paste:", "undo:", "redo:", "delete:"] {
    check(canvas.responds(to: Selector((action))), "picture handles \(action)")
}
check(controller.makeMenu().items.count == 4, "menu builds")

// Handles: reshape a mark by its points.
canvas.load(grayBase())
controller.window.setContentSize(NSSize(width: 900, height: 600))
controller.window.contentView?.layoutSubtreeIfNeeded()
func same(_ r: CGRect, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Bool {
    abs(r.minX - x) < 1.5 && abs(r.minY - y) < 1.5 && abs(r.width - w) < 1.5 && abs(r.height - h) < 1.5
}
func pointOf(_ handle: Handle) -> CGPoint {
    let view = canvas.handlePoints().first { $0.handle == handle }!.point
    return CGPoint(x: (view.x - canvas.imageRect.minX) / canvas.scale,
                   y: (view.y - canvas.imageRect.minY) / canvas.scale)
}

key(18)
drag((100, 100), (300, 200))
check(canvas.handlePoints().count == 2, "an arrow has a handle at each end")
drag((300, 200), (250, 400))
check(items.count == 1 && near(items[0].start, 100, 100) && near(items[0].end, 250, 400),
      "dragging the tip turns and stretches the arrow")
drag((100, 100), (60, 50))
check(items.count == 1 && near(items[0].start, 60, 50) && near(items[0].end, 250, 400), "the tail moves too")
canvas.undo(nil)
check(near(items[0].start, 100, 100), "reshaping can be undone")
click(175, 250)
drag((254, 397), (404, 297))
check(near(items[0].end, 400, 300), "grabbing a handle off centre does not make it jump: \(items[0].end)")
drag((400, 300), (102, 101))
check(items.count == 1 && near(items[0].end, 400, 300), "an arrow cannot be squeezed to nothing")

key(20)
drag((500, 100), (700, 300))
check(canvas.handlePoints().count == 8, "a frame has eight handles")
drag((700, 300), (760, 340))
check(items.count == 2 && same(items[1].rect, 500, 100, 260, 240), "corner handle: \(items[1].rect)")
drag((760, 220), (720, 300))
check(same(items[1].rect, 500, 100, 220, 240), "side handle changes the width only: \(items[1].rect)")
drag((610, 340), (650, 280))
check(same(items[1].rect, 500, 100, 220, 180), "top handle changes the height only: \(items[1].rect)")
drag((500, 100), (750, 320))
check(same(items[1].rect, 720, 280, 30, 40), "a corner pulled past the opposite one flips: \(items[1].rect)")
check(canvas.handlePoints().count == 6, "a narrow frame drops the handles in the middle of its short sides")
canvas.undo(nil)
click(500, 200)
drag((720, 280), (780, 250), .shift)
check(abs(items[1].rect.width - items[1].rect.height) < 0.5 && same(items[1].rect, 500, 100, 280, 280),
      "shift keeps a square while resizing: \(items[1].rect)")
drag((780, 380), (950, 700))
check(items[1].rect.maxX <= 800 && items[1].rect.maxY <= 500, "a handle stays inside the picture")

for tool: UInt16 in [19, 21, 22] {
    key(tool)
    drag((100, 300), (200, 400))
    let count = items.count
    drag((200, 300), (260, 260))
    check(items.count == count && same(items.last!.rect, 100, 260, 160, 140),
          "\(items.last!.tool) resizes by its corner: \(items.last!.rect)")
    canvas.delete(nil)
}

key(23)
click(300, 450)
canvas.editor?.insertText("Stretch me", replacementRange: NSRange(location: NSNotFound, length: 0))
canvas.commitText()
let label = items.last!
let unit = canvas.history.present!.base.unit
check(canvas.handlePoints().count == 1, "a label has one handle")
let corner = pointOf(.textCorner)
drag((corner.x, corner.y), (label.start.x + (corner.x - label.start.x) * 2,
                            label.start.y - (label.start.y - corner.y) * 2))
check(abs(items.last!.textScale - 2) < 0.05 && items.last!.start == label.start,
      "dragging the corner doubles the label: \(items.last!.textScale)")
check(items.last!.bounds(unit).width > label.bounds(unit).width * 1.8, "the bigger label takes more room")
check(difference(Renderer.flatten(canvas.history.present!.base, [items.last!])!,
                 Renderer.flatten(canvas.history.present!.base, [label])!).count > 100,
      "the copy gets the bigger text")
key(53)
check(canvas.handlePoints().isEmpty, "Esc hides the handles")

// Undo and redo buttons.
canvas.load(grayBase())
let undoButton = controller.undoButton, redoButton = controller.redoButton
key(18)
drag((100, 100), (300, 200))
check(undoButton.isEnabled && !redoButton.isEnabled, "after drawing only undo is available")
undoButton.performClick(nil)
check(items.isEmpty && redoButton.isEnabled, "the undo button removes the arrow")
redoButton.performClick(nil)
check(items.count == 1 && !redoButton.isEnabled, "the redo button brings it back")
drag((300, 200), (350, 300))
undoButton.performClick(nil)
check(near(items[0].end, 300, 200), "the button undoes reshaping too")
do {
    let fresh = AppController(pasteboard: NSPasteboard.withUniqueName(), defaults: defaults)
    fresh.canvas.load(grayBase())
    check(!fresh.undoButton.isEnabled && !fresh.redoButton.isEnabled, "nothing to undo on a new picture")
}
key(23)
click(300, 450)
canvas.editor?.insertText("abc", replacementRange: NSRange(location: NSNotFound, length: 0))
let beforeUndo = items.count
undoButton.performClick(nil)
check(canvas.editor != nil && canvas.editor?.string != "abc" && items.count == beforeUndo,
      "while typing, the button undoes the typing")
canvas.commitText()

// Paste, and picking up a new screenshot by itself.
let next = noiseBase(400, 200, dpi: 144)
Clipboard.write(next.cg, dpi: 144, to: board)
let marked = items
let open = canvas.history.present!.base
controller.takeFromClipboardIfUntouched()
check(canvas.history.present?.base === open, "unfinished marks are never replaced by themselves")
canvas.paste(nil)
check(canvas.history.present?.base.size == next.size && items.isEmpty, "⌘V replaces the picture")
canvas.undo(nil)
check(items == marked && canvas.history.present?.base === open, "undo returns the marked picture")
canvas.redo(nil)
Clipboard.write(grayBase(222, 111).cg, dpi: 72, to: board)
controller.takeFromClipboardIfUntouched()
check(canvas.history.present?.base.size == CGSize(width: 222, height: 111),
      "a clean picture is replaced by a new screenshot")

// A screenshot larger than the screen is shrunk to fit, its copy keeps full size.
canvas.load(grayBase(5000, 2600))
controller.fitWindow()
controller.window.contentView?.layoutSubtreeIfNeeded()
check(canvas.scale < 1 && canvas.imageRect.width <= canvas.bounds.width
        && canvas.imageRect.height <= canvas.bounds.height, "large picture fits: \(canvas.imageRect)")
canvas.copy(nil)
check(Clipboard.read(board)?.size == CGSize(width: 5000, height: 2600), "large picture is copied at full size")

// MARK: - Pictures for a visual check

func fakeScreenshot() -> BaseImage {
    let ctx = makeContext(900, 520)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSColor(white: 0.96, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 900, height: 520).fill()
    NSColor(white: 0.14, alpha: 1).setFill()
    NSRect(x: 450, y: 0, width: 450, height: 520).fill()
    for (i, line) in ["Account settings", "Name: John Example", "Email: john@example.com",
                      "Password: hunter2-secret", "Last login: yesterday"].enumerated() {
        (line as NSString).draw(at: NSPoint(x: 40, y: 450 - i * 40),
                                withAttributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.black])
        (line as NSString).draw(at: NSPoint(x: 490, y: 450 - i * 40),
                                withAttributes: [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.white])
    }
    NSGraphicsContext.restoreGraphicsState()
    return BaseImage(cg: ctx.makeImage()!, dpi: 72)
}

let demo: [Item] = [
    item(.blur, (36, 326), (290, 356)),
    item(.arrow, (380, 180), (230, 400)),
    item(.ellipse, (30, 280), (260, 320), ink: .blue),
    item(.rect, (30, 40), (200, 150), ink: .green),
    item(.roundRect, (240, 40), (420, 150), ink: .yellow),
    item(.arrow, (640, 160), (830, 250), ink: .white),
    item(.arrow, (610, 260), (500, 340), ink: .black),
    item(.rect, (480, 40), (640, 130), ink: .red, size: 0),
    item(.roundRect, (670, 40), (860, 130), ink: .red, size: 3),
    item(.text, (60, 250), (60, 250), ink: .red, text: "The bug is here"),
    item(.text, (480, 240), (480, 240), ink: .yellow, text: "two\nlines"),
    item(.text, (250, 200), (250, 200), ink: .white, size: 0, text: "small white"),
]
let fake = fakeScreenshot()
savePNG(Renderer.flatten(fake, demo)!, "demo.png")

canvas.load(fake)
key(18)
canvas.setInk(.red)
drag((380, 180), (230, 400))
key(23)
click(60, 250)
canvas.editor?.insertText("The bug is here", replacementRange: NSRange(location: NSNotFound, length: 0))
canvas.commitText()
key(19)
drag((500, 200), (760, 340))
controller.window.setContentSize(NSSize(width: 932, height: 604))
if let content = controller.window.contentView {
    content.layoutSubtreeIfNeeded()
    if let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
        content.cacheDisplay(in: content.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: "\(outputDirectory)/window.png"))
    }
}

board.releaseGlobally()
defaults.removePersistentDomain(forName: suite)
print("\(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
