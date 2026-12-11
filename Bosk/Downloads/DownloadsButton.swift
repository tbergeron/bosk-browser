import AppKit
import BoskCore
import UniformTypeIdentifiers

/// The top bar button for downloads. It shows only when the list has downloads of its window's
/// kind (normal or private). While files download, a ring around the arrow fills; a finished
/// download shows a check mark for a short time. A new download opens the list by itself.
@MainActor
final class DownloadsButton: NSButton, NSPopoverDelegate {
    private let isPrivate: Bool
    private let popover = NSPopover()
    private var list: DownloadsList?
    private let track = CAShapeLayer()
    private let ring = CAShapeLayer()
    private var checkmarkUntil: Date?
    private var autoCloseTimer: Timer?

    init(isPrivate: Bool) {
        self.isPrivate = isPrivate
        super.init(frame: NSRect(x: 0, y: 0, width: 28, height: 28))
        isBordered = false
        refusesFirstResponder = true
        toolTip = "Downloads"
        target = self
        action = #selector(toggle)
        popover.behavior = .transient
        popover.delegate = self
        wantsLayer = true
        for shape in [track, ring] {
            shape.fillColor = nil
            shape.lineWidth = 2
            shape.lineCap = .round
            shape.isHidden = true
            layer?.addSublayer(shape)
        }
        DownloadManager.shared.addObserver(self) { [weak self] change in self?.handle(change) }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var fittingSize: NSSize { isHidden ? .zero : NSSize(width: 28, height: 28) }

    private var items: [DownloadManager.Item] { DownloadManager.shared.items(isPrivate: isPrivate) }

    private func handle(_ change: DownloadManager.Change) {
        switch change {
        case .progress:
            updateIcon()
            list?.update()
        case .list:
            refresh()
        case .started(let item):
            refresh()
            guard isForThisWindow(item) else { return }
            bounce()
            show(automatically: true)
        case .finished(let item):
            if isForThisWindow(item) { checkmarkUntil = Date().addingTimeInterval(2) }
            refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.05) { [weak self] in
                MainActor.assumeIsolated { self?.updateIcon() }
            }
        }
    }

    /// The download's own window, or the front window when the tab of the download is gone.
    private func isForThisWindow(_ item: DownloadManager.Item) -> Bool {
        guard item.isPrivate == isPrivate, let window, window.isVisible else { return false }
        return item.window.map { $0 === window } ?? (window === NSApp.mainWindow)
    }

    private func refresh() {
        isHidden = items.isEmpty
        superview?.needsLayout = true
        updateIcon()
        guard popover.isShown else { return }
        // The button hides when the list is empty, so the popover must not stay open.
        if isHidden { return popover.close() }
        list?.reload()
    }

    // MARK: Icon

    private func updateIcon() {
        let running = items.filter { $0.state == .running }
        let symbol: String
        if !running.isEmpty {
            symbol = "arrow.down"
            contentTintColor = .controlAccentColor
            let known = running.filter { $0.total > 0 }
            let fraction = known.isEmpty ? nil
                : Double(known.map(\.received).reduce(0, +)) / Double(known.map(\.total).reduce(0, +))
            showRing(fraction)
        } else if let checkmarkUntil, checkmarkUntil > Date() {
            symbol = "checkmark.circle"
            contentTintColor = .systemGreen
            showRing(nil, visible: false)
        } else {
            symbol = "arrow.down.circle"
            contentTintColor = .topBarIcon
            showRing(nil, visible: false)
        }
        guard symbol != currentSymbol else { return }
        currentSymbol = symbol
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Downloads")
        // The arrow alone is smaller, so it fits in the ring.
        symbolConfiguration = .init(pointSize: symbol == "arrow.down" ? 10 : 14, weight: symbol == "arrow.down" ? .bold : .medium)
    }

    private var currentSymbol = ""

    /// - Parameter fraction: Nil while no download has a known size: a short arc turns.
    private func showRing(_ fraction: Double?, visible: Bool = true) {
        track.isHidden = !visible
        ring.isHidden = !visible
        guard visible else { return ring.removeAnimation(forKey: "spin") }
        ring.strokeEnd = fraction.map { max(0.03, min(1, $0)) } ?? 0.25
        let spins = fraction == nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if spins, ring.animation(forKey: "spin") == nil {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = isFlipped ? 2 * Double.pi : -2 * Double.pi
            spin.duration = 1
            spin.repeatCount = .infinity
            ring.add(spin, forKey: "spin")
        } else if !spins {
            ring.removeAnimation(forKey: "spin")
        }
    }

    override func layout() {
        super.layout()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let path = CGMutablePath()
        // From the top, clockwise on the screen.
        let top = isFlipped ? -Double.pi / 2 : Double.pi / 2
        path.addArc(center: center, radius: 8.5, startAngle: top, endAngle: top + (isFlipped ? 2 : -2) * .pi,
                    clockwise: !isFlipped)
        for shape in [track, ring] {
            shape.frame = bounds
            shape.path = path
        }
        updateColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        track.strokeColor = resolved(NSColor.labelColor.withAlphaComponent(0.15))
        ring.strokeColor = resolved(.controlAccentColor)
    }

    /// Makes the icon grow and spring back two times, so the user sees that a download started.
    /// The small icon alone in the corner did not catch the user's attention.
    private func bounce() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer else { return }
        // The layer of an NSView scales from its bottom-left corner, so move the center to the
        // corner, scale, and move it back.
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        func scaled(_ scale: CGFloat) -> NSValue {
            var transform = CATransform3DMakeTranslation(center.x, center.y, 0)
            transform = CATransform3DScale(transform, scale, scale, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(transform, -center.x, -center.y, 0))
        }
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = [1, 1.5, 0.9, 1.35, 0.95, 1].map(scaled)
        animation.duration = 0.9
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: "downloadStarted")
    }

    // MARK: Popover

    @objc private func toggle() {
        if popover.isShown { return popover.close() }
        show(automatically: false)
    }

    /// - Parameter automatically: A list that opened for a new download closes after a time,
    ///   when the pointer is not on it. A list the user opened stays until a click outside it.
    private func show(automatically: Bool) {
        autoCloseTimer?.invalidate()
        autoCloseTimer = nil
        if !popover.isShown {
            // The button was hidden until now: give it its place first, so the popover points at it.
            superview?.layoutSubtreeIfNeeded()
            let list = DownloadsList(isPrivate: isPrivate)
            self.list = list
            popover.contentViewController = list
            popover.show(relativeTo: bounds, of: self, preferredEdge: .maxY)
        } else if !automatically {
            return
        }
        guard automatically else { return }
        autoCloseTimer = .scheduledTimer(withTimeInterval: Defaults.downloadsAutoCloseDelay, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeIfPointerIsOutside() }
        }
    }

    /// popoverDidClose stops the timer.
    private func closeIfPointerIsOutside() {
        if let frame = list?.view.window?.frame, frame.contains(NSEvent.mouseLocation) { return }
        popover.close()
    }

    func popoverDidClose(_ notification: Notification) {
        autoCloseTimer?.invalidate()
        autoCloseTimer = nil
        list = nil
    }
}

/// The popover content: a header, then one row per download, newest first.
@MainActor
private final class DownloadsList: NSViewController {
    private let isPrivate: Bool
    private let rowsStack = FlippedStackView()
    private let scrollView = NSScrollView()
    private var scrollHeight: NSLayoutConstraint!
    private let clearButton = ClosureButton(title: "Clear")
    private var rows: [DownloadRow] = []

    init(isPrivate: Bool) {
        self.isPrivate = isPrivate
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let title = NSTextField(labelWithString: "Downloads")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        clearButton.toolTip = "Remove finished and failed downloads from the list"
        clearButton.onClick = { [weak self] in
            guard let self else { return }
            let done = DownloadManager.shared.items(isPrivate: self.isPrivate).filter { $0.state == .finished || $0.state == .failed }
            DownloadManager.shared.remove(done)
        }
        let folderButton = ClosureButton(symbol: "folder", tip: "Open Downloads Folder") {
            NSWorkspace.shared.open(Preferences.downloadFolder)
        }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let header = NSStackView(views: [title, spacer, clearButton, folderButton])
        header.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 6, right: 12)

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 2
        rowsStack.edgeInsets = NSEdgeInsets(top: 0, left: 16, bottom: 10, right: 16)
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = rowsStack
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        let clip = scrollView.contentView
        scrollHeight = scrollView.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            rowsStack.topAnchor.constraint(equalTo: clip.topAnchor),
            rowsStack.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            rowsStack.widthAnchor.constraint(equalTo: clip.widthAnchor),
            scrollHeight,
        ])

        let content = NSStackView(views: [header, scrollView])
        content.orientation = .vertical
        content.spacing = 0
        content.widthAnchor.constraint(equalToConstant: 360).isActive = true
        for view in [header, scrollView] { view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        view = content
        reload()
    }

    /// Makes the rows again when downloads were added or removed; else updates them in place,
    /// so the pointer's highlight and a click in progress stay.
    func reload() {
        let items = DownloadManager.shared.items(isPrivate: isPrivate)
        if items.count == rows.count, zip(items, rows).allSatisfy({ $0 === $1.item }) {
            update()
        } else {
            rows.forEach { $0.hoverView.removeFromSuperview() }
            rows = items.map(DownloadRow.init)
            rows.forEach { rowsStack.addArrangedSubview($0.hoverView) }
            rows.forEach { $0.hoverView.widthAnchor.constraint(equalTo: rowsStack.widthAnchor, constant: -32).isActive = true }
        }
        clearButton.isHidden = !items.contains { $0.state == .finished || $0.state == .failed }
        rowsStack.layoutSubtreeIfNeeded()
        scrollHeight.constant = min(rowsStack.fittingSize.height, 440)
        // The popover takes this size. Without it, the popover is narrower than the rows
        // and they go past the edges.
        preferredContentSize = view.fittingSize
    }

    func update() { rows.forEach { $0.update() } }
}

/// One download: file icon, name, status, a progress bar while it downloads, and buttons.
/// A click opens a finished file; a drag takes it to another app; a right-click shows all actions.
@MainActor
private final class DownloadRow: NSView, NSDraggingSource {
    let item: DownloadManager.Item
    private(set) var hoverView: HoverRowView!
    private let icon = NSImageView()
    private let name = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private let buttons = NSStackView()
    private var buttonsKey = ""
    private var isHovered = false
    private var mouseDownPoint: NSPoint?

    init(_ item: DownloadManager.Item) {
        self.item = item
        super.init(frame: .zero)
        icon.widthAnchor.constraint(equalToConstant: 32).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 32).isActive = true
        name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingMiddle
        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        status.lineBreakMode = .byTruncatingTail
        for label in [name, status] { label.setContentCompressionResistancePriority(.init(1), for: .horizontal) }
        bar.style = .bar
        bar.controlSize = .small
        bar.minValue = 0
        bar.maxValue = 1
        let text = NSStackView(views: [name, status, bar])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 2
        bar.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true
        buttons.spacing = 2
        buttons.setContentHuggingPriority(.required, for: .horizontal)
        // The text takes all the free width, so the bar is long and the buttons are at the right edge.
        // NSStackView has its own hugging setting; the content hugging one does not change its width.
        text.setHuggingPriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [icon, text, buttons])
        stack.distribution = .fill
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        hoverView = HoverRowView(self)
        hoverView.onHoverChange = { [weak self] hovered in
            self?.isHovered = hovered
            self?.updateButtonVisibility()
        }
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update() {
        let exists = item.fileExists
        name.stringValue = item.filename.isEmpty ? "Starting…" : item.filename
        name.textColor = item.state == .finished && !exists ? .secondaryLabelColor : .labelColor
        status.textColor = item.state == .failed ? .systemRed : .secondaryLabelColor
        status.stringValue = switch item.state {
            case .running: DownloadStatusText.running(received: item.received, total: item.total,
                                                      bytesPerSecond: item.speed.bytesPerSecond)
            case .paused: DownloadStatusText.paused(received: item.received, total: item.total)
            case .finished where exists: DownloadStatusText.finished(size: item.received,
                                                                     host: (item.pageURL ?? item.webURL)?.host())
            case .finished: "Deleted"
            case .failed: "Failed" + (item.error.map { " · " + $0 } ?? "")
        }
        bar.isHidden = !(item.state == .running || item.state == .paused)
        let indeterminate = item.state == .running && item.total <= 0
        if bar.isIndeterminate != indeterminate { bar.isIndeterminate = indeterminate }
        if indeterminate { bar.startAnimation(nil) } else { bar.stopAnimation(nil) }
        if item.total > 0 { bar.doubleValue = Double(item.received) / Double(item.total) }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(name.stringValue), \(status.stringValue)")

        // Rebuilt only when the state changes, so a button under the pointer is not replaced 4 times a second.
        let key = "\(item.state)-\(exists)-\(item.canRetry)"
        guard key != buttonsKey else { return }
        buttonsKey = key
        icon.image = exists ? NSWorkspace.shared.icon(forFile: item.destination!.path)
            : NSWorkspace.shared.icon(for: UTType(filenameExtension: (item.filename as NSString).pathExtension) ?? .data)
        icon.alphaValue = item.state == .finished && !exists ? 0.5 : 1
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for action in actions().filter(\.isButton) {
            buttons.addArrangedSubview(ClosureButton(symbol: action.symbol, tip: action.title, handler: action.run))
        }
        updateButtonVisibility()
    }

    /// A finished row shows its buttons only under the pointer, so the list stays quiet.
    /// Other rows always show them: their buttons are what the user came for.
    private func updateButtonVisibility() {
        buttons.alphaValue = item.state != .finished || isHovered ? 1 : 0
    }

    private struct Action {
        let title: String
        let symbol: String
        let isButton: Bool
        let run: () -> Void
    }

    /// The row buttons and the right-click menu, from one list.
    private func actions() -> [Action] {
        let manager = DownloadManager.shared
        let item = item
        let exists = item.fileExists
        var actions: [Action] = []
        func add(_ title: String, _ symbol: String, button: Bool, _ run: @escaping () -> Void) {
            actions.append(Action(title: title, symbol: symbol, isButton: button, run: run))
        }
        if item.state == .finished, exists, let url = item.destination {
            add("Open", "arrow.up.forward.app", button: false) { NSWorkspace.shared.open(url) }
            add("Show in Finder", "magnifyingglass", button: true) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        switch item.state {
        case .running: add("Pause", "pause.fill", button: true) { Task { await manager.pause(item) } }
        case .paused: add("Resume", "play.fill", button: true) { manager.resume(item) }
        case .failed, .finished:
            if !exists || item.state == .failed, item.canRetry {
                add("Retry", "arrow.clockwise", button: true) { manager.resume(item) }
            }
        }
        if let url = item.webURL {
            add("Copy Download Link", "link", button: false) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
        }
        switch item.state {
        case .running, .paused: add("Cancel", "xmark", button: true) { manager.cancel(item) }
        case .finished where exists:
            add("Remove from List", "xmark", button: false) { manager.remove([item]) }
            add("Move to Trash", "trash", button: true) { manager.delete(item) }
        case .finished, .failed: add("Remove from List", "xmark", button: true) { manager.remove([item]) }
        }
        return actions
    }

    // MARK: Mouse

    // The popover is not the key window: the first click must act.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Clicks on the labels and the icon go to the row; the buttons keep theirs.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let view = super.hitTest(point) else { return nil }
        return view is NSButton ? view : self
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 3,
              item.state == .finished, item.fileExists, let url = item.destination else { return }
        mouseDownPoint = nil
        let dragItem = NSDraggingItem(pasteboardWriter: url as NSURL)
        dragItem.setDraggingFrame(convert(icon.bounds, from: icon), contents: icon.image)
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        // Nil after a drag.
        guard mouseDownPoint != nil else { return }
        mouseDownPoint = nil
        if item.state == .finished, item.fileExists, let url = item.destination { NSWorkspace.shared.open(url) }
    }

    /// A copy: a move would take the file away from where the list says it is.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }

    /// VoiceOver's "show menu" opens the same menu as a right-click.
    override func accessibilityPerformShowMenu() -> Bool {
        makeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: isFlipped ? bounds.maxY : 0), in: self)
        return true
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        for action in actions() { menu.addItem(ClosureMenuItem(action.title, handler: action.run)) }
        return menu
    }
}

/// The rows start at the top of the scroll view, not at its bottom.
private final class FlippedStackView: NSStackView {
    override var isFlipped: Bool { true }
}

/// A small borderless button that runs a closure.
@MainActor
private final class ClosureButton: NSButton {
    var onClick: (() -> Void)?

    convenience init(symbol: String, tip: String, handler: @escaping () -> Void) {
        self.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        symbolConfiguration = .init(pointSize: 12, weight: .medium)
        contentTintColor = .secondaryLabelColor
        toolTip = tip
        onClick = handler
        widthAnchor.constraint(equalToConstant: 22).isActive = true
        heightAnchor.constraint(equalToConstant: 22).isActive = true
    }

    convenience init(title: String) {
        self.init(frame: .zero)
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
        ])
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false
        refusesFirstResponder = true
        target = self
        action = #selector(run)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func run() { onClick?() }
}
