import AppKit

/// One entry in the switcher, already resolved for display.
public struct SwitcherItem {
    public var id: UInt32
    public var title: String
    public var appName: String
    public var icon: CGImage?
    public var thumbnail: CGImage?
    public var aspect: CGFloat
    public var minimized = false
    public var hidden = false
    public var fullscreen = false
    public var badge: String?
    public var space: Int?

    public init(id: UInt32, title: String, appName: String, icon: CGImage? = nil, thumbnail: CGImage? = nil, aspect: CGFloat = 1.6) {
        self.id = id; self.title = title; self.appName = appName
        self.icon = icon; self.thumbnail = thumbnail; self.aspect = aspect
    }
}

public enum TileButton: Int, CaseIterable { case close, minimize, fullscreen }

/// Draws the switcher with plain layers. Nothing here allocates per frame, and tiles are reused.
public final class SwitcherView: NSView {
    public var onHover: ((Int) -> Void)?
    public var onClick: ((Int) -> Void)?
    public var onMiddleClick: ((Int) -> Void)?
    public var onScroll: ((Int) -> Void)?
    public var onButton: ((Int, TileButton) -> Void)?
    public var hoverButtons = false

    public private(set) var items: [SwitcherItem] = []
    public private(set) var layout = SwitcherLayout()
    public private(set) var selected = 0
    private var style = LayoutStyle.thumbnails
    private var look = Appearance()
    private var query: String?
    private var scale: CGFloat = 2

    private let clip = CALayer(), content = CALayer(), highlight = CALayer()
    private let search = CATextLayer(), searchIcon = CALayer(), footer = CATextLayer(), empty = CATextLayer()
    private let buttons = CALayer()
    private var tiles: [Tile] = []
    private var symbols: [String: CGImage] = [:]
    private var symbolKey = ""
    private var hovered: Int?
    private var hoverOrigin: NSPoint?
    private var scrollDebt: CGFloat = 0

    private final class Tile: CALayer {
        let thumb = CALayer(), icon = CALayer(), title = CATextLayer(), detail = CATextLayer()
        let status = CALayer(), badge = CATextLayer(), hint = CATextLayer()
        override init() {
            super.init()
            thumb.masksToBounds = true
            thumb.contentsGravity = .resizeAspectFill
            icon.contentsGravity = .resizeAspect
            // Smooth shrinking for small icons.
            icon.minificationFilter = .trilinear
            thumb.minificationFilter = .trilinear
            status.contentsGravity = .resizeAspect
            for text in [title, detail] { text.truncationMode = .end }
            for text in [badge, hint] { text.alignmentMode = .center }
            [thumb, icon, title, detail, status, badge, hint].forEach(addSublayer)
        }
        override init(layer: Any) { super.init(layer: layer) }
        required init?(coder: NSCoder) { fatalError() }
        override func action(forKey event: String) -> CAAction? { nil }
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        clip.masksToBounds = true
        layer?.addSublayer(clip)
        clip.addSublayer(content)
        content.addSublayer(highlight)
        [search, searchIcon, footer, empty].forEach { layer?.addSublayer($0) }
        footer.alignmentMode = .center
        footer.truncationMode = .end
        empty.alignmentMode = .center
        search.truncationMode = .start
        content.addSublayer(buttons)
        buttons.zPosition = 10
        for color in [NSColor.systemRed, .systemYellow, .systemGreen] {
            let dot = CALayer()
            dot.backgroundColor = color.cgColor
            dot.cornerRadius = 6.5
            dot.borderWidth = 0.5
            dot.borderColor = NSColor.black.withAlphaComponent(0.18).cgColor
            buttons.addSublayer(dot)
        }
        setAccessibilityRole(.list)
        setAccessibilityLabel("Window switcher")
    }
    required init?(coder: NSCoder) { fatalError() }

    public override var isFlipped: Bool { true }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Content

    /// Lays everything out and returns the panel size needed.
    @discardableResult
    public func configure(items: [SwitcherItem], selected: Int, style: LayoutStyle, appearance: Appearance,
                          bounds: CGSize, scale: CGFloat, query: String?) -> CGSize {
        self.items = items
        self.style = style
        self.look = appearance
        self.scale = scale
        self.query = query
        self.selected = min(max(selected, 0), max(items.count - 1, 0))
        layout = .compute(style: style, aspects: items.map(\.aspect), appearance: appearance, bounds: bounds, searching: query != nil)
        hovered = nil
        redraw()
        return layout.panel
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if !items.isEmpty { redraw() }
    }

    private func redraw() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let key = "\(effectiveAppearance.name.rawValue)\(scale)"
            if key != symbolKey { symbolKey = key; symbols = [:] }
            let edge = SwitcherLayout.edge, size = layout.panel
            clip.frame = CGRect(x: edge, y: edge + layout.header, width: size.width - edge * 2,
                                height: size.height - edge * 2 - layout.header - layout.footer)
            content.bounds = CGRect(x: 0, y: 0, width: clip.bounds.width, height: max(layout.contentHeight, clip.bounds.height))
            content.anchorPoint = .zero
            content.position = CGPoint(x: 0, y: scrollOffset())
            while tiles.count < items.count { let t = Tile(); content.addSublayer(t); tiles.append(t) }
            if tiles.count > items.count + 12 {
                tiles[(items.count + 12)...].forEach { $0.removeFromSuperlayer() }
                tiles.removeSubrange((items.count + 12)...)
            }
            for (i, tile) in tiles.enumerated() {
                tile.isHidden = i >= items.count
                if i < items.count { draw(tile, i) } else { tile.thumb.contents = nil }
            }
            drawChrome()
            buttons.isHidden = true
            placeHighlight()
            CATransaction.commit()
        }
    }

    private func drawChrome() {
        let edge = SwitcherLayout.edge, width = layout.panel.width
        let accent = NSColor.accent(look.accent)
        highlight.cornerCurve = .continuous
        highlight.cornerRadius = style == .list ? 9 : max(8, min(CGFloat(look.cornerRadius) - 10, 18))
        highlight.backgroundColor = look.selection == .outline ? nil
            : accent.withAlphaComponent(isDark ? 0.55 : 0.28).cgColor
        highlight.borderWidth = look.selection == .fill ? 0 : 2
        highlight.borderColor = accent.cgColor
        highlight.isHidden = items.isEmpty

        search.isHidden = query == nil
        searchIcon.isHidden = query == nil
        if let query {
            searchIcon.contents = symbol("magnifyingglass", 14, .secondaryLabelColor)
            searchIcon.contentsGravity = .resizeAspect
            searchIcon.frame = CGRect(x: edge + 6, y: edge + 5, width: 18, height: 18)
            let color: NSColor = query.isEmpty ? .tertiaryLabelColor : .labelColor
            set(search, query.isEmpty ? "Search windows" : query, 16, .regular, color)
            search.frame = CGRect(x: edge + 34, y: edge + 3, width: width - edge * 2 - 40, height: 24)
        }
        footer.isHidden = layout.footer == 0 || items.isEmpty
        footer.frame = CGRect(x: edge, y: layout.panel.height - edge - CGFloat(look.fontSize) - 6, width: width - edge * 2, height: CGFloat(look.fontSize) + 8)
        drawFooter()
        empty.isHidden = !items.isEmpty
        if items.isEmpty {
            set(empty, query?.isEmpty == false ? "No matches" : "No windows", 13, .medium, .secondaryLabelColor)
            empty.frame = CGRect(x: 0, y: edge + layout.header - (layout.header > 0 ? 8 : 9), width: width, height: 20)
        }
    }

    private func drawFooter() {
        guard layout.footer > 0, items.indices.contains(selected) else { return }
        set(footer, label(items[selected]), CGFloat(look.fontSize) + 0.5, .medium, .labelColor)
    }

    private func label(_ item: SwitcherItem) -> String {
        let title = item.title.isEmpty ? item.appName : item.title
        switch look.titles {
        case .window: return title
        case .app: return item.appName
        case .both: return title == item.appName ? title : "\(item.appName) — \(title)"
        case .none: return ""
        }
    }

    private func draw(_ tile: Tile, _ i: Int) {
        let item = items[i], frame = layout.tiles[i], pad = SwitcherLayout.tilePadding
        tile.frame = frame
        let faded = item.minimized || item.hidden
        let font = CGFloat(look.fontSize)
        tile.icon.contents = item.icon
        tile.icon.isHidden = false
        tile.detail.isHidden = true
        tile.thumb.isHidden = style != .thumbnails
        tile.title.isHidden = false
        tile.title.alignmentMode = .left
        tile.icon.opacity = faded ? 0.6 : 1

        var iconFrame = CGRect.zero, statusRight: CGFloat = 0, statusMidY: CGFloat = 0
        switch style {
        case .thumbnails:
            let box = CGRect(x: pad, y: pad, width: frame.width - pad * 2, height: layout.thumbHeight)
            // Fit the preview inside its box so window corners stay visible.
            var fit = box
            if item.thumbnail != nil {
                let w = min(box.width, box.height * item.aspect), h = min(box.height, w / max(item.aspect, 0.05))
                fit = CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h).integral
            }
            tile.thumb.frame = fit
            tile.thumb.cornerCurve = .continuous
            tile.thumb.cornerRadius = 8
            tile.thumb.opacity = faded ? 0.6 : 1
            tile.thumb.contents = item.thumbnail
            tile.thumb.borderWidth = 1 / scale
            tile.thumb.borderColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
            tile.thumb.backgroundColor = NSColor.labelColor.withAlphaComponent(item.thumbnail == nil ? 0.06 : 0).cgColor
            let below = box.maxY + 6, small: CGFloat = 20, line = max(font + 6, small)
            if item.thumbnail == nil {
                let big = min(64, box.height * 0.5)
                iconFrame = CGRect(x: box.midX - big / 2, y: box.midY - big / 2, width: big, height: big).integral
            } else {
                iconFrame = CGRect(x: pad, y: below + (line - small) / 2, width: small, height: small)
                tile.icon.isHidden = !look.showAppIcon
            }
            let inline = look.showAppIcon && item.thumbnail != nil
            let x = pad + (inline ? small + 6 : 2)
            statusRight = frame.width - pad
            statusMidY = below + line / 2
            let used = drawStatus(tile, item, right: statusRight, midY: statusMidY)
            set(tile.title, label(item), font, .medium, .labelColor)
            tile.title.frame = CGRect(x: x, y: below + (line - font * 1.25) / 2 - 0.5, width: max(0, frame.width - pad - x - used), height: font * 1.35)
        case .icons:
            iconFrame = CGRect(x: pad, y: pad, width: layout.iconSize, height: layout.iconSize)
            tile.title.isHidden = true
            _ = drawStatus(tile, item, right: frame.width - 5, midY: frame.height - 12)
        case .list:
            let s = layout.iconSize
            iconFrame = CGRect(x: 10, y: (frame.height - s) / 2, width: s, height: s).integral
            let x = look.showAppIcon ? iconFrame.maxX + 10 : 12
            tile.icon.isHidden = !look.showAppIcon
            let numbers: CGFloat = look.showNumbers && i < 9 ? 26 : 0
            let used = drawStatus(tile, item, right: frame.width - 12 - numbers, midY: frame.height / 2)
            let showDetail = look.titles != .app && look.titles != .none && !item.title.isEmpty && item.title != item.appName
            let detailWidth = showDetail ? min(frame.width * 0.28, CGFloat(item.appName.count) * font * 0.62 + 8) : 0
            let y = (frame.height - font * 1.25) / 2 - 0.5
            tile.detail.isHidden = !showDetail
            if showDetail {
                set(tile.detail, item.appName, font, .regular, NSColor.labelColor.withAlphaComponent(0.72))
                tile.detail.alignmentMode = .right
                tile.detail.frame = CGRect(x: frame.width - 12 - numbers - used - detailWidth, y: y, width: detailWidth, height: font * 1.35)
            }
            let title = look.titles == .app || item.title.isEmpty ? item.appName : (look.titles == .none ? "" : item.title)
            set(tile.title, title, font, .medium, .labelColor)
            tile.title.frame = CGRect(x: x, y: y, width: max(0, frame.width - 24 - numbers - used - detailWidth - x), height: font * 1.35)
        }
        tile.icon.frame = iconFrame
        drawBadge(tile, item, iconFrame)
        drawHint(tile, i, frame)
    }

    private func drawStatus(_ tile: Tile, _ item: SwitcherItem, right: CGFloat, midY: CGFloat) -> CGFloat {
        var name: String?
        if look.showStatus {
            if item.minimized { name = "minus.circle.fill" } else if item.hidden { name = "eye.slash.fill" }
            else if item.fullscreen { name = "arrow.up.left.and.arrow.down.right" }
        }
        if name == nil, look.showSpaces, let space = item.space { name = space <= 50 ? "\(space).square" : nil }
        tile.status.isHidden = name == nil
        guard let name else { return 0 }
        tile.status.contents = symbol(name, 11, .secondaryLabelColor)
        tile.status.frame = CGRect(x: right - 15, y: midY - 7.5, width: 15, height: 15)
        return 21
    }

    private func drawBadge(_ tile: Tile, _ item: SwitcherItem, _ icon: CGRect) {
        guard look.showBadges, !tile.icon.isHidden, let badge = item.badge, !badge.isEmpty else { tile.badge.isHidden = true; return }
        tile.badge.isHidden = false
        let size: CGFloat = icon.width >= 40 ? 12 : 9
        let text = badge.count > 4 ? "•" : badge
        set(tile.badge, text, size, .bold, .white)
        let h = size + 5, w = max(h, CGFloat(text.count) * size * 0.62 + 8)
        tile.badge.backgroundColor = NSColor.systemRed.cgColor
        tile.badge.cornerRadius = h / 2
        tile.badge.frame = CGRect(x: icon.maxX - w * 0.68, y: icon.minY - h * 0.28, width: w, height: h)
    }

    private func drawHint(_ tile: Tile, _ i: Int, _ frame: CGRect) {
        guard look.showNumbers, i < 9 else { tile.hint.isHidden = true; return }
        tile.hint.isHidden = false
        set(tile.hint, "\(i + 1)", 11, .semibold, style == .list ? .secondaryLabelColor : .white)
        tile.hint.cornerRadius = 5
        tile.hint.backgroundColor = (style == .list ? NSColor.labelColor.withAlphaComponent(0.08)
            : NSColor.black.withAlphaComponent(0.6)).cgColor
        tile.hint.frame = style == .list ? CGRect(x: frame.width - 30, y: frame.height / 2 - 8, width: 18, height: 16)
            : CGRect(x: 12, y: 12, width: 18, height: 16)
    }

    private func set(_ layer: CATextLayer, _ text: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor) {
        layer.contentsScale = scale
        layer.font = NSFont.systemFont(ofSize: size, weight: weight)
        layer.fontSize = size
        layer.foregroundColor = color.cgColor
        layer.string = text
    }

    private func symbol(_ name: String, _ size: CGFloat, _ color: NSColor) -> CGImage? {
        let key = "\(name)\(size)"
        if let hit = symbols[key] { return hit }
        let image = Draw.symbol(name, size: size, color: color, scale: scale)
        symbols[key] = image
        return image
    }

    private var isDark: Bool { effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    // MARK: - Updates

    public func update(id: UInt32, thumbnail: CGImage?) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].thumbnail = thumbnail
        refresh(i)
    }

    public func update(id: UInt32, title: String? = nil, badge: String?? = nil) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        if let title { items[i].title = title }
        if let badge { items[i].badge = badge }
        refresh(i)
    }

    private func refresh(_ i: Int) {
        guard tiles.indices.contains(i), layout.tiles.indices.contains(i) else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            draw(tiles[i], i)
            if i == selected { drawFooter() }
            CATransaction.commit()
        }
    }

    /// Drops every image so an idle switcher holds no previews.
    public func clear() {
        items = []
        for tile in tiles { tile.thumb.contents = nil; tile.icon.contents = nil }
    }

    public func select(_ index: Int) {
        guard items.indices.contains(index), index != selected else { return }
        selected = index
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let oldHighlight = highlight.presentation()?.frame ?? highlight.frame
        let oldScroll = content.presentation()?.position.y ?? content.position.y
        content.position.y = scrollOffset()
        placeHighlight()
        effectiveAppearance.performAsCurrentDrawingAppearance { drawFooter() }
        CATransaction.commit()
        if look.motion != .none, !reduce {
            slide(highlight, "position", NSValue(point: CGPoint(x: oldHighlight.midX, y: oldHighlight.midY)))
            slide(highlight, "bounds", NSValue(rect: CGRect(origin: .zero, size: oldHighlight.size)))
            if oldScroll != content.position.y { slide(content, "position.y", oldScroll) }
        }
        NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [
            .announcement: "\(items[index].title), \(items[index].appName)", .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    private func slide(_ layer: CALayer, _ key: String, _ from: Any) {
        let animation: CABasicAnimation
        if look.motion == .fluid {
            let spring = CASpringAnimation(keyPath: key)
            spring.stiffness = 520; spring.damping = 34; spring.mass = 1
            spring.duration = spring.settlingDuration
            animation = spring
        } else {
            animation = CABasicAnimation(keyPath: key)
            animation.duration = 0.11
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        animation.fromValue = from
        layer.add(animation, forKey: key)
    }

    private func placeHighlight() {
        guard layout.tiles.indices.contains(selected) else { return }
        highlight.frame = layout.tiles[selected]
    }

    private func scrollOffset() -> CGFloat {
        guard layout.tiles.indices.contains(selected) else { return 0 }
        let visible = clip.bounds.height, tile = layout.tiles[selected]
        guard layout.contentHeight > visible + 0.5 else { return 0 }
        return -min(max(tile.midY - visible / 2, 0), layout.contentHeight - visible).rounded()
    }

    // MARK: - Mouse

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    /// Ignore the pointer until it really moves, so a panel opening under it does not steal the selection.
    public func resetHover() { hoverOrigin = NSEvent.mouseLocation; hovered = nil; scrollDebt = 0 }

    private func index(at event: NSEvent) -> Int? {
        let p = content.convert(convert(event.locationInWindow, from: nil), from: layer)
        return layout.tiles.firstIndex { $0.contains(p) }
    }

    private func button(at event: NSEvent) -> TileButton? {
        guard !buttons.isHidden else { return nil }
        let p = buttons.convert(convert(event.locationInWindow, from: nil), from: layer)
        return buttons.sublayers?.firstIndex { $0.frame.insetBy(dx: -3, dy: -5).contains(p) }.flatMap(TileButton.init)
    }

    public override func mouseMoved(with event: NSEvent) {
        if let origin = hoverOrigin {
            let now = NSEvent.mouseLocation
            guard hypot(now.x - origin.x, now.y - origin.y) > 4 else { return }
            hoverOrigin = nil
        }
        let i = index(at: event)
        guard i != hovered else { return }
        hovered = i
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        buttons.isHidden = i == nil || !hoverButtons || style != .thumbnails
        if let i, !buttons.isHidden {
            let t = layout.tiles[i]
            buttons.frame = CGRect(x: t.minX + 15, y: t.minY + 15, width: 60, height: 13)
            for (n, dot) in (buttons.sublayers ?? []).enumerated() { dot.frame = CGRect(x: CGFloat(n) * 19, y: 0, width: 13, height: 13) }
        }
        CATransaction.commit()
        if let i { onHover?(i) }
    }

    public override func mouseExited(with event: NSEvent) { hovered = nil; buttons.isHidden = true }

    public override func mouseDown(with event: NSEvent) {
        guard let i = index(at: event) else { return }
        if let button = button(at: event) { onButton?(i, button) } else { onClick?(i) }
    }

    public override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2, let i = index(at: event) { onMiddleClick?(i) }
    }

    public override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty else { return }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        scrollDebt += event.hasPreciseScrollingDeltas ? delta : delta * 28
        let steps = Int(scrollDebt / 28)
        if steps != 0 { scrollDebt -= CGFloat(steps) * 28; onScroll?(-steps) }
    }
}

// MARK: - Surface

/// The switcher plus its background material. Used by the real panel and by the live preview in Settings.
public final class SwitcherSurface: NSView {
    public let switcher = SwitcherView()
    private var backdrop: NSView?
    private var builtFor: MaterialChoice?

    public func apply(_ look: Appearance, size: CGSize) {
        switch look.theme {
        case .auto: appearance = nil
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        }
        setFrameSize(size)
        let frame = CGRect(origin: .zero, size: size)
        // The system materials already honour Reduce Transparency.
        if builtFor != look.material { rebuild(look.material) }
        builtFor = look.material
        backdrop?.frame = frame
        switcher.frame = frame
        let radius = min(CGFloat(look.cornerRadius), size.height / 2)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let base = NSColor.windowBackgroundColor
            if #available(macOS 26, *), let glass = backdrop as? NSGlassEffectView {
                glass.cornerRadius = radius
                glass.tintColor = look.tint > 0.01 ? base.withAlphaComponent(look.tint) : nil
            } else if let blur = backdrop as? NSVisualEffectView {
                blur.layer?.cornerRadius = radius
                blur.layer?.cornerCurve = .continuous
                blur.layer?.borderWidth = 1
                blur.layer?.borderColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
                blur.subviews.first?.frame = frame
                blur.subviews.first?.layer?.backgroundColor = base.withAlphaComponent(look.tint * 0.8).cgColor
            } else if let layer = backdrop?.layer {
                layer.backgroundColor = base.cgColor
                layer.cornerRadius = radius
                layer.cornerCurve = .continuous
                layer.borderWidth = 1
                layer.borderColor = NSColor.separatorColor.cgColor
            }
        }
        // The window server cuts shadows from the square blur region, so frosted panels use a hairline instead.
        window?.hasShadow = look.material != .frosted
    }

    private func rebuild(_ material: MaterialChoice) {
        backdrop?.removeFromSuperview()
        switcher.removeFromSuperview()
        let view: NSView
        if material == .glass, #available(macOS 26, *) {
            view = NSGlassEffectView()
        } else if material == .solid {
            view = NSView()
            view.wantsLayer = true
        } else {
            let blur = NSVisualEffectView()
            blur.material = .popover
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.masksToBounds = true
            let tint = NSView()
            tint.wantsLayer = true
            blur.addSubview(tint)
            view = blur
        }
        backdrop = view
        addSubview(view)
        addSubview(switcher)
    }
}
