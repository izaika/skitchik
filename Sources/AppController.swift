import AppKit

/// A round colour button.
final class SwatchButton: NSButton {
    let ink: Ink
    var isPicked = false { didSet { needsDisplay = true } }

    init(ink: Ink, target: AnyObject, action: Selector) {
        self.ink = ink
        super.init(frame: NSRect(x: 0, y: 0, width: 26, height: 26))
        self.target = target
        self.action = action
        title = ""
        isBordered = false
        refusesFirstResponder = true
        toolTip = "\(ink.title) (Tab — следующий)"
        setAccessibilityLabel(ink.title)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: 26, height: 26) }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 5, dy: 5))
        ink.color.setFill()
        circle.fill()
        NSColor.gray.withAlphaComponent(0.6).setStroke()
        circle.lineWidth = 1
        circle.stroke()
        if isPicked {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5))
            ring.lineWidth = 2
            NSColor.controlAccentColor.setStroke()
            ring.stroke()
        }
    }
}

final class AppController: NSObject {
    static let barHeight: CGFloat = 52
    static let minimumSize = NSSize(width: 880, height: 440)

    let window: NSWindow
    let canvas: CanvasView
    private let tools = NSSegmentedControl()
    private var swatches: [SwatchButton] = []
    private(set) var undoButton = NSButton()
    private(set) var redoButton = NSButton()
    private var lastSeenChange = -1

    init(pasteboard: NSPasteboard = .general, defaults: UserDefaults = .standard) {
        window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.minimumSize),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        canvas = CanvasView(defaults: defaults)
        canvas.pasteboard = pasteboard
        super.init()

        window.title = "Skitchik"
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.contentMinSize = Self.minimumSize
        window.contentView = makeContent()
        window.initialFirstResponder = canvas

        canvas.onStateChange = { [weak self] in self?.syncToolbar() }
        canvas.onPasted = { [weak self] in
            guard let self else { return }
            self.lastSeenChange = self.canvas.pasteboard.changeCount
            self.fitWindow()
        }
        syncToolbar()
    }

    // MARK: - Layout

    private func makeContent() -> NSView {
        let size = Self.minimumSize
        let content = NSView(frame: NSRect(origin: .zero, size: size))

        let symbols = ["arrow.up.right", "circle", "rectangle", "app", "textformat", "square.grid.3x3.fill"]
        tools.segmentCount = Tool.allCases.count
        tools.trackingMode = .selectOne
        for tool in Tool.allCases {
            let i = tool.rawValue
            tools.setImage(NSImage(systemSymbolName: symbols[i], accessibilityDescription: tool.title), forSegment: i)
            tools.setLabel("\(i + 1)", forSegment: i)
            tools.setImageScaling(.scaleProportionallyDown, forSegment: i)
            tools.setWidth(54, forSegment: i)
            tools.setToolTip("\(tool.title) — клавиша \(i + 1)", forSegment: i)
        }
        tools.controlSize = .large
        tools.target = self
        tools.action = #selector(pickTool(_:))
        tools.refusesFirstResponder = true

        swatches = Ink.allCases.map { SwatchButton(ink: $0, target: self, action: #selector(pickInk(_:))) }
        let colors = NSStackView(views: swatches)
        colors.spacing = 0

        let sizes = NSStackView(views: [
            button("−", #selector(CanvasView.smaller(_:)), tip: "Тоньше и мельче (⌘−)"),
            button("+", #selector(CanvasView.bigger(_:)), tip: "Толще и крупнее (⌘+)"),
        ])
        sizes.spacing = 2

        undoButton = button("", #selector(CanvasView.undo(_:)), tip: "Отменить (⌘Z)")
        redoButton = button("", #selector(CanvasView.redo(_:)), tip: "Вернуть (⇧⌘Z)")
        for (button, symbol, label) in [(undoButton, "arrow.uturn.backward", "Отменить"),
                                        (redoButton, "arrow.uturn.forward", "Вернуть")] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel(label)
        }
        let steps = NSStackView(views: [undoButton, redoButton])
        steps.spacing = 2

        let copy = button("Копировать ⌘C", #selector(CanvasView.copy(_:)), tip: "Скопировать картинку и закрыть")

        let bar = NSStackView(views: [steps, tools, colors, sizes, NSView(), copy])
        bar.spacing = 14
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        // This initialiser turns autoresizing off; without it the bar stays where it first was.
        bar.translatesAutoresizingMaskIntoConstraints = true
        bar.frame = NSRect(x: 0, y: size.height - Self.barHeight, width: size.width, height: Self.barHeight)
        bar.autoresizingMask = [.width, .minYMargin]

        canvas.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height - Self.barHeight)
        canvas.autoresizingMask = [.width, .height]

        content.addSubview(canvas)
        content.addSubview(bar)
        return content
    }

    private func button(_ title: String, _ action: Selector, tip: String) -> NSButton {
        let button = NSButton(title: title, target: canvas, action: action)
        button.bezelStyle = .rounded
        button.controlSize = .large
        button.refusesFirstResponder = true
        button.toolTip = tip
        return button
    }

    @objc private func pickTool(_ sender: NSSegmentedControl) {
        if let tool = Tool(rawValue: sender.selectedSegment) { canvas.setTool(tool) }
    }

    @objc private func pickInk(_ sender: SwatchButton) {
        canvas.setInk(sender.ink)
    }

    private func syncToolbar() {
        tools.selectedSegment = canvas.tool.rawValue
        for swatch in swatches { swatch.isPicked = swatch.ink == canvas.ink }
        // While a label is being typed they act on the typing.
        undoButton.isEnabled = canvas.editor != nil || canvas.history.canUndo
        redoButton.isEnabled = canvas.editor != nil || canvas.history.canRedo
    }

    /// Sizes the window to the picture, within the screen the pointer is on.
    func fitWindow() {
        guard let base = canvas.history.present?.base else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let padding = CanvasView.padding * 2
        let width = base.size.width / base.pixelsPerPoint + padding
        let height = base.size.height / base.pixelsPerPoint + padding + Self.barHeight
        window.setContentSize(NSSize(
            width: min(max(width.rounded(.up), Self.minimumSize.width), visible.width * 0.95),
            height: min(max(height.rounded(.up), Self.minimumSize.height), visible.height * 0.92)))
        let frame = window.frame
        window.setFrameOrigin(NSPoint(x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2))
    }

    func show() {
        fitWindow()
        if canvas.history.present == nil { window.center() }
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    /// Picks up a new screenshot without ⌘V, but never over unfinished marks.
    func takeFromClipboardIfUntouched() {
        let pasteboard = canvas.pasteboard
        guard canvas.history.items.isEmpty, canvas.editor == nil,
              pasteboard.changeCount != lastSeenChange else { return }
        lastSeenChange = pasteboard.changeCount
        guard Clipboard.hasImage(pasteboard), Clipboard.mayReadUnprompted(pasteboard) else {
            canvas.needsDisplay = true
            return
        }
        if let image = Clipboard.read(pasteboard) {
            canvas.load(image)
            fitWindow()
        }
        canvas.needsDisplay = true
    }

    // MARK: - Menu

    func makeMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            item.submenu = menu
            main.addItem(item)
            return menu
        }
        @discardableResult
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String,
                 _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }

        let app = submenu("Skitchik")
        add(app, "Скрыть Skitchik", #selector(NSApplication.hide(_:)), "h")
        add(app, "Завершить Skitchik", #selector(NSApplication.terminate(_:)), "q")

        let file = submenu("Файл")
        add(file, "Закрыть", #selector(NSWindow.performClose(_:)), "w")

        // Actions go to whatever has focus: the picture, or the label being typed.
        let edit = submenu("Правка")
        add(edit, "Отменить", #selector(CanvasView.undo(_:)), "z")
        add(edit, "Вернуть", #selector(CanvasView.redo(_:)), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Вырезать", #selector(NSText.cut(_:)), "x")
        add(edit, "Копировать", #selector(NSText.copy(_:)), "c")
        add(edit, "Вставить", #selector(NSText.paste(_:)), "v")
        add(edit, "Удалить", #selector(NSText.delete(_:)), "")
        add(edit, "Выделить всё", #selector(NSText.selectAll(_:)), "a")

        let view = submenu("Вид")
        add(view, "Крупнее", #selector(CanvasView.bigger(_:)), "=")
        let plus = add(view, "Крупнее", #selector(CanvasView.bigger(_:)), "+")
        plus.isHidden = true
        plus.allowsKeyEquivalentWhenHidden = true
        add(view, "Мельче", #selector(CanvasView.smaller(_:)), "-")

        return main
    }
}
