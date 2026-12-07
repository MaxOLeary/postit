// Postit — native macOS Liquid Glass post-its.
//
// Freeform text on real Liquid Glass (macOS 26). Type anything; it auto-saves.
// A note's body is a stack of blocks: freeform text plus collapsible sections
// (Obsidian-style folds) inserted at the cursor from the toolbar's ▸ chevron.
// Select a fold's title and drag it and the whole fold moves with it, landing
// wherever the line shows — between blocks or mid-paragraph, which splits the
// text around it. Drag anywhere to move, grab an edge/corner to resize. The top
// strip, left to right: "+" to spawn another note, the ▸ add-section button,
// the ink ring (hover it and the swatches drop down in a thin glass column),
// and a size button whose readout follows the cursor and whose hover drops a
// menu of every size; on the right, the meeting bubble and ✕. Typing shortcuts: double-tap
// a capital trigger (RR / GG / BB for ink, WW for white, ## for a section) and
// both characters vanish, replaced by the action; "---" then a space becomes a
// horizontal line; Shift+↑/↓ steps the font size at the cursor. A line reading ":math" turns the lines below it into a
// live calculator — arithmetic, unit and currency conversions, variables —
// with answers painted in green (":end" stops it). Every note remembers its
// blocks, font size, and position across launches. A menu-bar item lists every
// saved note so you can reopen (or delete) any. Zero runtime dependencies.
//
// ── File map ─────────────────────────────────────────────────────────────
// One file on purpose: this plus PORTING.md (repo root) is the whole app.
// Sections, in order (jump by MARK):
//
//   Look & feel      Style — every color, size, font, and timing constant
//   Chrome helpers   shared button / hover-zone builders for the toolbar
//   Model            Block + NoteData, the entire saved-note data model
//   Persistence      NoteStore: per-note JSON on disk + the Markdown mirror
//   Math engine      MathEngine + CurrencyRates — ":math" mode evaluation;
//                    results are draw-time only, never in the saved note
//   Window           GlassWindow, the borderless key-taking window
//   Block views      column plumbing (grip, divider) and the two block view
//                    types (growing text view, collapsible section)
//   One note         NoteController — builds a window, owns its columns,
//                    routes every editing behavior (typing shortcuts,
//                    auto-cap, ink-follows-cursor), snapshots to NoteData
//   Manager          NotesManager — all open notes, drag-to-dock
//                    conjoining, the menu-bar switcher
//   App / Boot       AppDelegate + entry point
//
// Porting: PORTING.md specs the look, behaviors, and data format
// platform-independently and maps each macOS-only API to an acceptable
// substitute — start there before rebuilding this on another OS.

import Cocoa
import CryptoKit

// MARK: - Look & feel

private enum Style {
    static let defaultSize   = NSSize(width: 320, height: 340)
    static let cornerRadius:  CGFloat = 26
    static let padding:       CGFloat = 14
    static let stripHeight:   CGFloat = 30
    static let defaultFont:   CGFloat = 15
    static let minFont:       CGFloat = 10
    static let maxFont:       CGFloat = 40
    /// The size readout shows a 1-based rank (smallest size = 1) instead of the
    /// raw point size, so the scale reads 1, 2, 3, … up from the minimum.
    static func sizeRank(_ size: CGFloat) -> Int { Int(round(size)) - Int(minFont) + 1 }
    static let textColor      = NSColor(calibratedWhite: 0.97, alpha: 1.0)
    // Checklist: text and strike color of a done line (view-only, never stored).
    static let doneColor      = NSColor(calibratedWhite: 1.0, alpha: 0.45)
    static let chromeColor    = NSColor(calibratedWhite: 1.0, alpha: 0.55)
    // Selection fill shared by the body text views and the title field
    // editor: translucent, so recolored text shows live under the highlight
    // (the system default paints selected text its own color until deselect).
    static let selectionColor = NSColor(calibratedRed: 0.36, green: 0.52, blue: 0.92, alpha: 0.40)
    // Math mode: the inline "= result" annotation painted after a math line —
    // a soft mint, bright enough to read on the dark glass but clearly not one
    // of the ink swatches. The gap before it scales with the line's font size.
    static let mathResultColor = NSColor(calibratedRed: 0.38, green: 0.87, blue: 0.50, alpha: 0.95)
    static let mathGapFactor: CGFloat = 0.9
    // Conjoined notes: drag one note onto another's edge and they merge into
    // one window with side-by-side columns.
    static let minColumnWidth: CGFloat = 160
    static let gripHeight:     CGFloat = 14
    static let dockZoneWidth:  CGFloat = 56
    // How long a note must hover over another's edge before the merge arms —
    // a drag just passing through should never conjoin.
    static let dockDwell: TimeInterval = 0.9
    static let separatorColor  = NSColor(calibratedWhite: 1.0, alpha: 0.14)
    // Horizontal rule ("---" then Enter). White, strongest at the middle of
    // the line and gone at the ends. 0.60 over the dark glass matches the
    // hairline's peak (about #a1a1a1 on #191919).
    static let rulePeakAlpha: CGFloat = 0.75
    // Dragging a section by its title: the section dims in place, a snapshot
    // of it follows the cursor, and a line marks where it will land.
    static let dragSourceAlpha: CGFloat = 0.28
    static let dragGhostAlpha:  CGFloat = 0.85
    static let dropMarkerColor = NSColor(calibratedRed: 0.36, green: 0.52, blue: 0.92, alpha: 0.95)
    // How far the mouse must travel from a title selection before the gesture
    // becomes a section drag instead of a click.
    static let dragThreshold:   CGFloat = 4
    // Peak of the dock-glow gradient — brightest at the note's edge, fading
    // to clear toward the content.
    static let dockGlowColor   = NSColor(calibratedWhite: 1.0, alpha: 0.30)
    // Two tints: the calm look when idle, and a brighter one while focused to
    // counteract macOS dimming the glass on the active window.
    // Note drawer: a thin bar tucked into the left padding at half height;
    // click it and a note-card listing every saved note slides in from the
    // left edge, pushing the body text right. Fixed order, drag rows to move.
    static let drawerWidth:    CGFloat = 140     // default; drag the handle to resize
    static let drawerMinWidth: CGFloat = 100
    static let drawerGap:      CGFloat = 14      // between the drawer and the body; the handle lives here
    static let drawerInsetTop: CGFloat = 8       // below the toolbar strip
    static let drawerInsetBot: CGFloat = cornerRadius + 2   // clear of the corner curve
    static let drawerRadius:   CGFloat = 18
    static let drawerTabH:     CGFloat = 160
    static let drawerRowH:     CGFloat = 34
    static let drawerRowGap:   CGFloat = 6
    static let drawerTint      = NSColor(calibratedWhite: 0.85, alpha: 0.10)
    // Drawer handle: a whisper at rest, a bit clearer on hover so you can
    // still find it. withAlphaComponent replaces chromeColor's own alpha.
    static let drawerTabIdle:  CGFloat = 0.113
    static let drawerTabHot:   CGFloat = 0.27
    static let drawerCard      = NSColor(calibratedWhite: 1.0, alpha: 0.07)
    static let drawerCardEdge  = NSColor(calibratedWhite: 1.0, alpha: 0.10)
    static let drawerHover     = NSColor(calibratedWhite: 1.0, alpha: 0.14)
    // Swipe-to-delete: two-finger swipe a row left and a trash button slides
    // out from under it (Mail-style); tap it to delete, swipe back to cancel.
    static let drawerSwipeW:   CGFloat = 52
    static let drawerDeleteRed = NSColor(calibratedRed: 0.839, green: 0.220, blue: 0.173, alpha: 0.95)
    // Hanging panels: the size menu and the ink swatches each drop out of the
    // toolbar strip in a thin glass column — straight top edge glued to the
    // tab that opened them (size button / ink tab), rounded bottom corners,
    // the drawer's tint and shadow. The tab is shorter than the strip, so the
    // panel overlaps the strip's bottom padding and there is no gap.
    static let panelRadius:    CGFloat = 12
    static let tabHeight:      CGFloat = 22
    static let tabRadius:      CGFloat = 6
    static let panelAttach:    CGFloat = (stripHeight - tabHeight) / 2
    // Extra pixel so the glass tucks under the tab and kills the hairline.
    static let panelTuck:      CGFloat = 1
    static let sizeMenuWidth:  CGFloat = 34
    static let sizeRowHeight:  CGFloat = 18
    static let sizeMenuVisible: Int = 10   // ranks on screen; the rest scroll
    static let inkPanelWidth:  CGFloat = 24
    static let inkDotGap:      CGFloat = 6
    static let panelHover      = NSColor(calibratedWhite: 1.0, alpha: 0.14)
    static let panelEdge       = NSColor(calibratedWhite: 1.0, alpha: 0.18)
    // The note's glass edge (EdgeLightView): a hairline of caught light along
    // the rim, and a soft shade that fades inward from it over `edgeShadeWidth`
    // points. Both faint on purpose; they only have to keep a note's outline
    // readable where it lies on top of another note.
    static let edgeRim         = NSColor(calibratedWhite: 1.0, alpha: 0.10)
    static let edgeShade       = NSColor(calibratedWhite: 0.0, alpha: 0.45)
    static let edgeShadeWidth: CGFloat = 10
    static let idleTint       = NSColor(calibratedWhite: 0.16, alpha: 0.18)
    static let focusedTint    = NSColor(calibratedWhite: 0.85, alpha: 0.12)
    // Ink swatches — red, green, blue, the green matching the color :math
    // paints its answers in. They live in a popout tray: hover it to
    // slide the swatches out; they tuck back in when the mouse leaves. Click a
    // swatch to color the selection (and the ink you type with from the cursor
    // on); click the hollow ring to go back to the default white.
    static let inks: [(name: String, color: NSColor)] = [
        ("Red",    NSColor(calibratedRed: 0.839, green: 0.220, blue: 0.173, alpha: 1)), // #D6382C
        ("Green",  NSColor(calibratedRed: 0.38,  green: 0.87,  blue: 0.50,  alpha: 1)), // #61DE80, the :math answer green
        ("Blue",   NSColor(calibratedRed: 0.345, green: 0.690, blue: 0.925, alpha: 1)), // #58B0EC sky blue
    ]

    /// The ink a double-tap trigger character selects, or nil for "W" (and
    /// anything else), which means back to the default white.
    static func ink(for ch: Character) -> (name: String, color: NSColor)? {
        inks.first { $0.name.first == ch }
    }

    /// The retired yellow swatch. Notes written before green replaced it still
    /// carry this color in their RTF (and "Yellow" in their section ink names),
    /// so both paths below fold it into the green swatch on the way in.
    /// Retired ink colors, folded into the green swatch when a note loads: the
    /// old yellow, and the paler green that briefly replaced it.
    static let retiredInks = [
        NSColor(calibratedRed: 0.949, green: 0.886, blue: 0.227, alpha: 1), // yellow
        NSColor(calibratedRed: 0.55,  green: 0.87,  blue: 0.56,  alpha: 1), // pale green
        NSColor(calibratedRed: 0.27,  green: 0.87,  blue: 0.42,  alpha: 1), // vivid green
    ]

    /// The color of a named swatch, or the default white for nil/unknown.
    static func inkColor(named name: String?) -> NSColor {
        if name == "Yellow" { return inkColor(named: "Green") }
        return inks.first { $0.name == name }?.color ?? textColor
    }

    /// Rewrites every run of retired ink in place as the current green.
    static func regreenRetiredInks(_ storage: NSTextStorage) {
        let retired = retiredInks.compactMap { $0.usingColorSpace(.genericRGB) }
        let green = inkColor(named: "Green")
        let whole = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.enumerateAttribute(.foregroundColor, in: whole) { value, range, _ in
            guard let c = (value as? NSColor)?.usingColorSpace(.genericRGB) else { return }
            let stale = retired.contains {
                abs($0.redComponent   - c.redComponent)   < 0.06 &&
                abs($0.greenComponent - c.greenComponent) < 0.06 &&
                abs($0.blueComponent  - c.blueComponent)  < 0.06
            }
            if stale { storage.addAttribute(.foregroundColor, value: green, range: range) }
        }
        storage.endEditing()
    }

    // Note text is set in Libron (OFL, bundled in Contents/Resources/Fonts and
    // registered through ATSApplicationFontsPath). Chrome stays in the system
    // font. Falls back to the system font if the bundle is missing it.
    static func noteFont(_ size: CGFloat) -> NSFont {
        NSFont(name: "Libron-Regular", size: size) ?? .systemFont(ofSize: size)
    }

    /// Moves every proportional run onto Libron, keeping its size and its
    /// bold/italic. Old notes saved the system font (RTF stores it as
    /// HelveticaNeue); monospaced runs are left alone.
    static func libronize(_ storage: NSTextStorage) {
        guard NSFont(name: "Libron-Regular", size: 12) != nil else { return }
        let fm = NSFontManager.shared
        let whole = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.enumerateAttribute(.font, in: whole) { value, range, _ in
            guard let f = value as? NSFont, f.familyName != "Libron", !f.isFixedPitch else { return }
            var lib = noteFont(f.pointSize)
            let traits = fm.traits(of: f)
            if traits.contains(.boldFontMask)   { lib = fm.convert(lib, toHaveTrait: .boldFontMask) }
            if traits.contains(.italicFontMask) { lib = fm.convert(lib, toHaveTrait: .italicFontMask) }
            storage.addAttribute(.font, value: lib, range: range)
        }
        storage.endEditing()
    }

    /// The ink swatch a color corresponds to (within a small tolerance, so a
    /// color that round-tripped through RTF on the pasteboard still matches),
    /// or nil for anything that isn't one of our swatches — foreign colors
    /// pasted from other apps included. Lets a paste keep Postit ink while
    /// neutralizing outside colors.
    static func matchedInk(_ color: NSColor?) -> NSColor? {
        guard let c = color?.usingColorSpace(.genericRGB) else { return nil }
        for ink in inks {
            guard let ic = ink.color.usingColorSpace(.genericRGB) else { continue }
            if abs(ic.redComponent - c.redComponent) < 0.06,
               abs(ic.greenComponent - c.greenComponent) < 0.06,
               abs(ic.blueComponent - c.blueComponent) < 0.06 {
                return ink.color
            }
        }
        return nil
    }

    /// Every character that can arm a double-tap shortcut: the ink initials
    /// plus "W" (back to white) and "#" (new section). Derived from `inks` so
    /// a new swatch's trigger works without touching the detection gates.
    static let shortcutTriggers = inks.map { String($0.name.prefix(1)) }.joined() + "W#"
}

// MARK: - Chrome helpers

/// An SF Symbol image at a given point size (semibold by default).
private func symbolImage(_ name: String, point: CGFloat,
                        weight: NSFont.Weight = .semibold) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: point, weight: weight))
}

/// An invisible, click-through view that reports mouse enter/exit — the ink
/// tray sits under one so hovering slides the swatches out and leaving tucks
/// them back in, no clicks needed. Tracking areas fire independent of hit
/// testing, so returning nil from hitTest keeps clicks flowing to the buttons.
private final class HoverZone: NSView {
    var onEnter: (() -> Void)?
    var onExit: (() -> Void)?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent)  { onExit?() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Empty view that never eats clicks — holds the hanging-panel outline.
private final class ClickThroughView: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Status text that never eats clicks — window-drag and the body underneath
/// keep working while a copy confirmation is showing.
private final class ClickThroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Photoshop-style "Add Noise" (monochromatic) over the glass, under the text.
/// One global amount, 0...1, set from the menu-bar slider; every open note
/// listens for `didChange` and updates live.
enum Grain {
    static let key = "GrainAmount"
    static let didChange = Notification.Name("PostitGrainDidChange")
    /// Most opaque the grain gets with the slider all the way up.
    static let maxOpacity: Float = 0.35

    /// Max's pick, used until someone moves the slider.
    static let defaultAmount = 0.17

    static var amount: Double {
        get { UserDefaults.standard.object(forKey: key) as? Double ?? defaultAmount }
        set {
            UserDefaults.standard.set(min(max(newValue, 0), 1), forKey: key)
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }

    /// A 256px tile of random grey specks at 2x, so one speck is one Retina
    /// pixel. Each pixel is black or white at a random strength, so the grain
    /// both darkens and lightens the glass the way Photoshop's does.
    static let tile: NSImage = {
        let px = 256
        var bytes = [UInt8](repeating: 0, count: px * px * 4)
        for i in 0..<(px * px) {
            let a = UInt8.random(in: 0...255)
            let v: UInt8 = Bool.random() ? a : 0     // premultiplied white or black
            bytes[i * 4] = v; bytes[i * 4 + 1] = v; bytes[i * 4 + 2] = v
            bytes[i * 4 + 3] = a
        }
        let cg = bytes.withUnsafeMutableBytes { buf -> CGImage in
            let ctx = CGContext(data: buf.baseAddress, width: px, height: px,
                                bitsPerComponent: 8, bytesPerRow: px * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            return ctx.makeImage()!
        }
        return NSImage(cgImage: cg, size: NSSize(width: px / 2, height: px / 2))
    }()
}

/// The grain layer itself. Clicks fall through to the window so dragging
/// the note by its background still works.
private final class GrainView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(patternImage: Grain.tile).cgColor
        layer?.cornerRadius = Style.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        refresh()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh),
                                               name: Grain.didChange, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    @objc private func refresh() {
        let a = Float(Grain.amount) * Grain.maxOpacity
        layer?.opacity = a
        isHidden = a == 0
    }
}

/// The glass edge. Two stacked notes share one tint, so the front note's
/// outline sinks into the one behind it; the window has no shadow and the
/// glass's own edge spill is clipped away (it left blocks in the corner
/// notches). This puts the edge back the way thick glass shows it: a 1pt
/// hairline of light right at the rim, and a shade that bends inward from
/// the edge and fades out over a few points. No stroke wider than a hair,
/// nothing outside the note. Sits over the grain, under the UI; clicks fall
/// through so dragging by the background still works.
private final class EdgeLightView: NSView {
    private let rim = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layer?.cornerRadius = Style.cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        // The hairline is a layer border so its corners follow the same
        // continuous curve as the glass mask; a stroked CGPath is circular at
        // the corners and drifts off the edge there.
        rim.borderWidth = 1
        rim.borderColor = Style.edgeRim.cgColor
        rim.cornerRadius = Style.cornerRadius
        rim.cornerCurve = .continuous
        rim.frame = bounds
        layer?.addSublayer(rim)
    }
    required init?(coder: NSCoder) { fatalError() }
    // No mouseDownCanMoveWindow override here: it would mark the whole note
    // (this view covers it) as a no-drag region, freezing the window in place.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rim.frame = bounds
        CATransaction.commit()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = Style.cornerRadius
        let w = Style.edgeShadeWidth
        let shape = CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil)
        // Inner shade: fill everything *outside* the note's shape and let the
        // fill's shadow spill inward. The clip throws the fill itself away and
        // keeps only the spill, so the shade is darkest at the rim and gone
        // `w` points in.
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        ctx.setShadow(offset: .zero, blur: w, color: Style.edgeShade.cgColor)
        ctx.addRect(bounds.insetBy(dx: -w * 3, dy: -w * 3))
        ctx.addPath(shape)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }
}

/// Menu-bar row: "Grain" and a slider that drives `Grain.amount` live.
private final class GrainSliderRow: NSView {
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 220, height: 28))
        let label = NSTextField(labelWithString: "Grain")
        label.font = .menuFont(ofSize: 0)
        label.frame = NSRect(x: 14, y: 5, width: 50, height: 18)
        addSubview(label)
        let s = NSSlider(value: Grain.amount, minValue: 0, maxValue: 1,
                         target: self, action: #selector(moved(_:)))
        s.isContinuous = true
        s.controlSize = .small
        s.frame = NSRect(x: 64, y: 4, width: 142, height: 20)
        addSubview(s)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func moved(_ s: NSSlider) { Grain.amount = s.doubleValue }
}

/// The bare chassis every chrome control shares: borderless, momentary, and
/// never stealing keyboard focus from the text.
private func bareButton(frame: NSRect = .zero,
                        target: AnyObject? = nil, action: Selector? = nil) -> NSButton {
    let b = NSButton(frame: frame)
    b.title = ""
    b.isBordered = false
    b.setButtonType(.momentaryChange)
    b.refusesFirstResponder = true          // don't steal focus from the text
    b.target = target
    b.action = action
    return b
}

/// Debrief's 16×16 pixel speech bubble, centered in `size` (18 for the menu
/// bar; the note chrome draws it at 14 with `pixel` = 14/16 so the art fills
/// the smaller box). Template so it takes the chrome / menu-bar tint.
private func speechBubbleImage(size: CGFloat = 18, pixel: CGFloat = 1) -> NSImage {
    let rows = [
        "..############..",
        ".#............#.",
        "#..............#",
        "#..###########.#",
        "#..............#",
        "#..######......#",
        "#..............#",
        "#..#########...#",
        "#..............#",
        "#..............#",
        ".#............#.",
        "..###...######..",
        "....#..#........",
        "....#.#.........",
        "....##..........",
        "....#..........."
    ]
    let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
        NSGraphicsContext.current?.shouldAntialias = false
        NSGraphicsContext.current?.imageInterpolation = .none
        NSColor.black.setFill()
        let origin = (size - 16 * pixel) / 2
        for (row, line) in rows.enumerated() {
            for (col, ch) in line.enumerated() where ch == "#" {
                let x = origin + CGFloat(col) * pixel
                let y = origin + CGFloat(15 - row) * pixel
                NSRect(x: x, y: y, width: pixel, height: pixel).fill()
            }
        }
        return true
    }
    img.isTemplate = true
    return img
}

private func whisperAppExists() -> Bool {
    FileManager.default.fileExists(atPath: "/Applications/Whisper.app")
}

/// A borderless, glyph-only button in the chrome tint — the shared look for
/// every toolbar/section symbol button (+ chevrons, switcher, disclosure, ✕).
private func chromeSymbolButton(_ symbol: String, point: CGFloat,
                               target: AnyObject?, action: Selector) -> NSButton {
    let b = bareButton(target: target, action: action)
    b.bezelStyle = .regularSquare
    b.imagePosition = .imageOnly
    b.imageScaling = .scaleProportionallyDown
    b.image = symbolImage(symbol, point: point)
    b.contentTintColor = Style.chromeColor
    return b
}

/// Combined outline of a hanging panel: 6pt on the tab, 12pt on the body.
private func hangingPath(in rect: CGRect) -> CGPath {
    let t = min(Style.tabRadius, rect.width / 2, rect.height / 2)
    let b = min(Style.panelRadius, rect.width / 2, rect.height / 2)
    let p = CGMutablePath()
    p.move(to: CGPoint(x: rect.minX + b, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.maxX - b, y: rect.minY))
    p.addArc(center: CGPoint(x: rect.maxX - b, y: rect.minY + b),
             radius: b, startAngle: .pi * 1.5, endAngle: 0, clockwise: false)
    p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - t))
    p.addArc(center: CGPoint(x: rect.maxX - t, y: rect.maxY - t),
             radius: t, startAngle: 0, endAngle: .pi / 2, clockwise: false)
    p.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY))
    p.addArc(center: CGPoint(x: rect.minX + t, y: rect.maxY - t),
             radius: t, startAngle: .pi / 2, endAngle: .pi, clockwise: false)
    p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + b))
    p.addArc(center: CGPoint(x: rect.minX + b, y: rect.minY + b),
             radius: b, startAngle: .pi, endAngle: .pi * 1.5, clockwise: false)
    p.closeSubpath()
    return p
}

/// A thin glass column hanging off a toolbar tab — the size menu and the ink
/// swatches each live in one. The view grows upward over the tab so one glass
/// shape (and one white outline) wraps tab + body. `frame` is the body;
/// `content` is that body. The path mask lives only on the glass, never on
/// `content` — a layer mask on an NSScrollView ancestor kills scrolling.
private final class HangingPanel: NSView {
    let content = NSView()
    let bodyHeight: CGFloat
    private let glassHost = ClickThroughView()
    private let glassMask = CAShapeLayer()
    private let rim = ClickThroughView()
    private let stroke = CAShapeLayer()
    private var glass: NSView?

    override var mouseDownCanMoveWindow: Bool { false }

    init(frame: NSRect, tabHeight: CGFloat = Style.tabHeight) {
        self.bodyHeight = frame.height
        var full = frame
        full.size.height += tabHeight - Style.panelTuck
        super.init(frame: full)
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -4)
        layer?.masksToBounds = false

        glassHost.wantsLayer = true
        glassHost.layer?.mask = glassMask
        addSubview(glassHost)

        let backing: NSView
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView(frame: .zero)
            g.cornerRadius = 0
            g.tintColor = Style.drawerTint
            backing = g
        } else {
            let v = NSVisualEffectView(frame: .zero)
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            let tint = NSView(frame: v.bounds)
            tint.autoresizingMask = [.width, .height]
            tint.wantsLayer = true
            tint.layer?.backgroundColor = Style.drawerTint.cgColor
            v.addSubview(tint)
            backing = v
        }
        glassHost.addSubview(backing)
        glass = backing

        // Body only, sized now so dots/rows added next land in a real frame
        // (a 0-size content + minYMargin autoresizing yeets them into the tab).
        content.frame = NSRect(x: 0, y: 0, width: full.width, height: bodyHeight)
        content.autoresizingMask = [.width, .maxYMargin]
        content.wantsLayer = true
        content.layer?.cornerRadius = Style.panelRadius
        content.layer?.cornerCurve = .continuous
        content.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        content.layer?.masksToBounds = true
        addSubview(content)

        rim.wantsLayer = true
        stroke.fillColor = nil
        stroke.strokeColor = Style.panelEdge.cgColor
        stroke.lineWidth = 1
        stroke.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        rim.layer?.addSublayer(stroke)
        addSubview(rim)
    }
    required init?(coder: NSCoder) { fatalError("unused") }

    override func layout() {
        super.layout()
        glassHost.frame = bounds
        rim.frame = bounds
        content.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bodyHeight)
        glass?.frame = bounds.insetBy(dx: -2, dy: -2)
        let local = CGRect(origin: .zero, size: bounds.size)
        let path = hangingPath(in: local)
        glassMask.frame = local
        glassMask.path = path
        stroke.frame = local
        stroke.path = path
        layer?.shadowPath = path
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // `point` is in the superview (same as SizeButton / SizeRow).
        guard frame.contains(point) else { return nil }
        let local = convert(point, from: superview)
        if local.y >= bodyHeight - Style.panelTuck { return nil }
        if let hit = content.hitTest(local) { return hit }
        return content
    }

    override func scrollWheel(with event: NSEvent) {
        // Never let a wheel event fall through to the note's column scroller.
        guard let scroll = content.subviews.compactMap({ $0 as? NSScrollView }).first else { return }
        let saved = scroll.nextResponder
        scroll.nextResponder = nil
        scroll.scrollWheel(with: event)
        scroll.nextResponder = saved
    }
}

/// The font-size control: two stacked chevrons and the rank readout acting as
/// ONE button. Hovering lights a pill and opens the size menu (same as the
/// ink ring). The chevrons are a picture of "size", not steppers — stepping is
/// Shift+↑/↓ and the app menu.
private final class SizeButton: NSView {
    var onHover: (() -> Void)?
    let label = NSTextField(labelWithString: "")
    private let up = NSImageView()
    private let down = NSImageView()
    private var hot = false { didSet { repaint() } }
    var isOpen = false { didSet { repaint() } }

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.isOpaque = false
        layer?.cornerRadius = Style.tabRadius
        layer?.cornerCurve = .continuous
        for (v, name, y) in [(up, "chevron.up", frame.height - 10), (down, "chevron.down", 3)] {
            v.frame = NSRect(x: 3, y: y, width: 11, height: 7)
            v.image = symbolImage(name, point: 8)
            v.imageScaling = .scaleProportionallyDown
            v.contentTintColor = Style.chromeColor
            addSubview(v)
        }
        label.frame = NSRect(x: 15, y: (frame.height - 16) / 2, width: frame.width - 18, height: 16)
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        label.textColor = Style.chromeColor
        label.alignment = .center
        addSubview(label)
        toolTip = "Text size"
    }
    required init?(coder: NSCoder) { fatalError("unused") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { hot = true; onHover?() }
    override func mouseExited(with event: NSEvent)  { hot = false }
    // The whole pill is the target; the chevrons and label never eat the click.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    private func repaint() {
        // Open: clear, so the hanging panel's glass shows through as one piece.
        let fill: NSColor? = isOpen ? nil
            : hot ? NSColor(calibratedWhite: 1, alpha: 0.10)
            : nil
        layer?.backgroundColor = fill?.cgColor
        layer?.isOpaque = false
        layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner,
                                .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        let tint = (hot || isOpen) ? NSColor(calibratedWhite: 1, alpha: 0.85) : Style.chromeColor
        up.contentTintColor = tint
        down.contentTintColor = tint
        label.textColor = tint
    }
}

/// Highlight behind the ink ring. When the swatch column is open it lights
/// the same way as the size button, so ring + column read as one piece.
private final class InkTab: NSView {
    var isOpen = false { didSet { repaint() } }

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        // No layer: a clear layer-backed view still composites opaque and
        // hides the glass tab sitting behind the strip.
    }
    required init?(coder: NSCoder) { fatalError("unused") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func repaint() {}
}

/// One row of the size menu: a rank number, hover highlight, the selection
/// blue when it's the current size.
private final class SizeRow: NSView {
    var onTap: (() -> Void)?
    let rank: Int
    var isCurrent = false { didSet { repaint() } }
    private var hot = false { didSet { repaint() } }
    private let label: NSTextField

    override var mouseDownCanMoveWindow: Bool { false }

    init(rank: Int, width: CGFloat) {
        self.rank = rank
        label = NSTextField(labelWithString: "\(rank)")
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: Style.sizeRowHeight))
        wantsLayer = true
        layer?.cornerRadius = 5
        layer?.cornerCurve = .continuous
        label.frame = NSRect(x: 0, y: 1, width: width, height: 16)
        label.autoresizingMask = [.width]
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        label.alignment = .center
        addSubview(label)
        repaint()
    }
    required init?(coder: NSCoder) { fatalError("unused") }

    func setHot(_ on: Bool) { if hot != on { hot = on } }
    override func mouseDown(with event: NSEvent) { onTap?() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    private func repaint() {
        layer?.backgroundColor = isCurrent ? Style.selectionColor.cgColor
            : hot ? Style.panelHover.cgColor : NSColor.clear.cgColor
        label.textColor = isCurrent ? .white : NSColor(calibratedWhite: 1, alpha: 0.85)
    }
}

/// One tracking area for the whole size list. Per-row enter/exit misses when
/// the list scrolls under a still cursor, so every row the pointer passed
/// stays lit. This picks the row under the cursor on move and on scroll.
private final class SizeListTracker: NSView {
    var rows: [SizeRow] = []
    private var boundsObs: NSObjectProtocol?

    override var mouseDownCanMoveWindow: Bool { false }

    deinit {
        if let boundsObs { NotificationCenter.default.removeObserver(boundsObs) }
    }

    func attach(to scroll: NSScrollView) {
        if let boundsObs { NotificationCenter.default.removeObserver(boundsObs) }
        scroll.contentView.postsBoundsChangedNotifications = true
        boundsObs = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: scroll.contentView,
            queue: .main
        ) { [weak self] _ in self?.refreshFromCursor() }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) { pick(at: event.locationInWindow) }
    override func mouseEntered(with event: NSEvent) { pick(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { clear() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func refreshFromCursor() {
        guard let window else { clear(); return }
        pick(at: window.mouseLocationOutsideOfEventStream)
    }

    private func pick(at windowPoint: NSPoint) {
        var hit: SizeRow?
        for r in rows {
            let p = r.convert(windowPoint, from: nil)
            if r.bounds.contains(p) { hit = r; break }
        }
        for r in rows { r.setHot(r === hit) }
    }

    private func clear() { rows.forEach { $0.setHot(false) } }
}

// MARK: - Model

/// One piece of a note's body. A note is an ordered list of these: freeform
/// `text` runs interleaved with collapsible `section`s (title + foldable body),
/// Obsidian-style. Codable so the whole note round-trips to JSON.
struct Block: Codable {
    enum Kind: String, Codable { case text, section }
    var kind: Kind
    var rtf: String? = nil          // base64 RTF of the body (text block or section body)
    var text: String = ""           // plain fallback of the body
    var title: String = ""          // section header (ignored for text blocks)
    var collapsed: Bool = false     // section fold state (ignored for text blocks)
    var titleSize: CGFloat? = nil   // section header font size (nil = legacy default)
    var titleInk: String? = nil     // section header ink by swatch name (nil = white)
    var images: [ImageRef]? = nil   // inline images, keyed by offset into the stripped body

    var rtfData: Data? { rtf.flatMap { Data(base64Encoded: $0) } }
}

/// One inline image in a block body. The image bytes live in ImageStore, not
/// the note JSON. `at` is a UTF-16 offset into the block's saved `text`/`rtf`,
/// which have the attachment characters taken out; `width` is the display
/// width in points (drawn at min(width, line width), aspect kept).
struct ImageRef: Codable, Equatable {
    var at: Int
    var file: String
    var width: CGFloat
}

/// The saved state of one note. Codable so it round-trips to a small JSON file.
struct NoteData: Codable {
    var id: String
    var text: String = ""                       // switcher summary + legacy plain fallback
    var rtf: String? = nil                      // legacy single-body RTF (first text block, for old readers)
    var fontSize: CGFloat = Style.defaultFont   // last-chosen size - default for new typing / new notes
    var frame: [CGFloat] = []                   // [x, y, w, h] in screen coords; empty == "unset"
    var blocks: [Block]? = nil                  // the block content model; nil on legacy notes
    var columns: [[Block]]? = nil               // conjoined multi-column body; nil == single column
    var columnWeights: [CGFloat]? = nil         // per-column width fractions (sum 1); nil == equal
    var space: String? = nil                    // uuid of the desktop Space it sat on; nil == wherever

    /// The RTF payload decoded back to Data, if present.
    var rtfData: Data? { rtf.flatMap { Data(base64Encoded: $0) } }

    /// Blocks to build the note from — migrating a legacy single-body note into
    /// one text block so nothing that predates the block model is lost.
    var resolvedBlocks: [Block] {
        if let b = blocks, !b.isEmpty { return b }
        return [Block(kind: .text, rtf: rtf, text: text)]
    }

    /// Columns to build the note from — single-column and legacy notes resolve
    /// to one column via resolvedBlocks.
    var resolvedColumns: [[Block]] {
        if let c = columns, !c.isEmpty { return c }
        return [resolvedBlocks]
    }

    /// A short label for the menu-bar switcher: the first non-empty line,
    /// trimmed and capped. Empty notes read as "Untitled note".
    var displayTitle: String { NoteData.title(from: text) }

    /// True when nothing was ever typed: every block's plain text is blank
    /// (whitespace / bullet dots only) and no section has a title. Blank
    /// notes should never persist, so a saved file matching this is a ghost.
    var isBlank: Bool {
        resolvedColumns.allSatisfy { col in
            col.allSatisfy {
                Bullets.isBlank($0.text)
                    && $0.title.trimmingCharacters(in: .whitespaces).isEmpty
                    && ($0.images?.isEmpty ?? true)
            }
        }
    }

    static func title(from raw: String) -> String {
        // Skip the math-mode marker lines so a note that opens with ":math"
        // titles from its first real line. Image placeholders never title.
        let raw = raw.replacingOccurrences(of: ImageStore.placeholder, with: "")
        let firstLine = raw.split(whereSeparator: { $0.isNewline }).first { line in
            let t = line.trimmingCharacters(in: .whitespaces)
            let lower = t.lowercased()
            return lower != ":math" && lower != ":end" && !Rule.isMarkerLine(t)
        }.map(String.init) ?? ""
        let trimmed = firstLine.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "Untitled note" }
        return trimmed.count > 40 ? String(trimmed.prefix(40)) + "…" : trimmed
    }
}

/// Turns a markdown/plain file (Finder Open With, `open -a Postit file.md`)
/// into a note: YAML front matter dropped, first ATX h1 is the switcher title,
/// ATX h2s become sections (Transcript starts collapsed). No headings → one
/// text block of the original contents, so a plain .txt still opens as-is.
enum MarkdownImport {
    struct Result {
        var title: String
        var blocks: [Block]
    }

    static func parse(_ raw: String) -> Result {
        let source = raw.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = stripYAML(source)

        var h1: String? = nil
        var sawH2 = false
        var preamble: [String] = []
        var sections: [(title: String, lines: [String])] = []
        var current: [String] = []
        var sectionTitle: String? = nil

        func flushChunk() {
            if let title = sectionTitle {
                sections.append((title, current))
            } else {
                preamble.append(contentsOf: current)
            }
            current = []
        }

        for line in lines {
            if isRule(line) { continue }
            if h1 == nil, let title = atx(line, level: 1) {
                h1 = title
                continue
            }
            if let title = atx(line, level: 2) {
                sawH2 = true
                flushChunk()
                sectionTitle = title
                continue
            }
            current.append(line)
        }
        flushChunk()

        if h1 == nil && !sawH2 {
            return Result(title: raw, blocks: [Block(kind: .text, text: raw)])
        }

        var blocks: [Block] = []
        // Switcher titles from the first block (currentSummary); flush()
        // overwrites NoteData.text. Put the h1 text (no "# ") in the lead
        // text block so the switcher stays "Meeting — …".
        var lead = joined(preamble)
        if let h1 {
            lead = lead.isEmpty ? h1 : h1 + "\n\n" + lead
        }
        if !lead.isEmpty {
            blocks.append(Block(kind: .text, text: lead))
        }
        for section in sections {
            let collapsed = section.title.lowercased() == "transcript"
            blocks.append(Block(kind: .section, text: joined(section.lines),
                                title: section.title, collapsed: collapsed))
        }
        if blocks.isEmpty {
            blocks = [Block(kind: .text, text: raw)]
        }
        return Result(title: h1 ?? sections.first?.title ?? raw, blocks: blocks)
    }

    /// Drop a leading YAML fence: first line `---`, through the next line that
    /// is only `---`, plus the following blank line. Unclosed fence is left.
    private static func stripYAML(_ source: String) -> [String] {
        let lines = source.split(omittingEmptySubsequences: false,
                                 whereSeparator: \.isNewline).map(String.init)
        guard lines.first.map(isRule) == true else { return lines }
        guard let close = lines.dropFirst().firstIndex(where: isRule) else { return lines }
        var rest = Array(lines[(close + 1)...])
        if rest.first.map({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) == true {
            rest.removeFirst()
        }
        return rest
    }

    private static func isRule(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces) == "---"
    }

    /// ATX heading at `level` (`# ` / `## `) at line start. Rejects deeper
    /// headings so `###` is not an h2.
    private static func atx(_ line: String, level: Int) -> String? {
        let marks = String(repeating: "#", count: level)
        guard line.hasPrefix(marks + " "), !line.hasPrefix(marks + "#") else { return nil }
        return String(line.dropFirst(level + 1)).trimmingCharacters(in: .whitespaces)
    }

    private static func joined(_ lines: [String]) -> String {
        var a = lines
        while a.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { a.removeFirst() }
        while a.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { a.removeLast() }
        return a.joined(separator: "\n")
    }
}

// MARK: - Persistence

/// Reads and writes note JSON files under Application Support/Postit/notes.
/// One file per note (`<uuid>.json`). Saves are debounced so a burst of
/// keystrokes writes to disk once, not once per character.
final class NoteStore {
    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first!
        let d = base.appendingPathComponent("Postit/notes", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: d, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        // Also clamp a directory an older build already created under the
        // default umask, so existing installs stop being world-readable too.
        try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                               ofItemAtPath: d.path)
        return d
    }()

    /// Note bodies are personal, and an atomic write creates a fresh file each
    /// time under whatever the process umask allows — which on a shared Mac is
    /// world-readable. Re-clamp to owner-only after every write.
    fileprivate static func ownerOnly(_ url: URL) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600],
                                               ofItemAtPath: url.path)
    }

    /// Just enough of a note to label it in the switcher.
    private struct NoteHead: Codable { let id: String; let text: String }

    /// Every saved note's JSON file, sorted by a filesystem date key
    /// (fetched once per file, not per comparison).
    private static func noteFiles(sortedBy key: URLResourceKey, ascending: Bool) -> [URL] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [key]) else { return [] }
        return urls.filter { $0.pathExtension == "json" }
            .map { u in (u, (try? u.resourceValues(forKeys: [key]))?.allValues[key] as? Date
                            ?? .distantPast) }
            .sorted { ascending ? $0.1 < $1.1 : $0.1 > $1.1 }
            .map(\.0)
    }

    /// Lightweight list for the switcher: (id, title) per saved note, oldest
    /// first. Decodes only id + text so it skips materializing every note's
    /// blocks and base64 RTF — which the menu never needs.
    static func loadHeads() -> [(id: String, title: String)] {
        noteFiles(sortedBy: .creationDateKey, ascending: true).compactMap { url in
            guard let data = try? Data(contentsOf: url),
                  let head = try? JSONDecoder().decode(NoteHead.self, from: data) else { return nil }
            return (head.id, NoteData.title(from: head.text))
        }
    }

    /// The single "main" note to restore on launch: the one edited most
    /// recently. A reload brings back just that one window instead of every
    /// note ever created — the others stay saved on disk (nothing is deleted),
    /// they just aren't reopened. Returns nil if there are no saved notes.
    static func loadMostRecent() -> NoteData? {
        for url in noteFiles(sortedBy: .contentModificationDateKey, ascending: false) {
            if let data = try? Data(contentsOf: url),
               let note = try? JSONDecoder().decode(NoteData.self, from: data) {
                return note
            }
        }
        return nil
    }

    /// Load one saved note by id (used by the switcher to reopen a closed note).
    static func load(id: String) -> NoteData? {
        let url = dir.appendingPathComponent("\(id).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(NoteData.self, from: data)
    }

    /// One-time import of the pre-multi-note single file (Postit/note.txt).
    /// Returns a note if that file exists with real content, and writes it out
    /// as a proper JSON note so it becomes permanent. The original note.txt is
    /// left in place as a backup — nothing is deleted.
    static func migrateLegacyNote() -> NoteData? {
        let legacy = dir.deletingLastPathComponent().appendingPathComponent("note.txt")
        guard let text = try? String(contentsOf: legacy, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let note = NoteData(id: UUID().uuidString, text: text)
        NoteStore(id: note.id).saveNow(note)
        return note
    }

    private let id: String
    private let url: URL
    private var pending: DispatchWorkItem?

    init(id: String) {
        self.id = id
        url = NoteStore.dir.appendingPathComponent("\(id).json")
    }

    // MARK: Markdown mirror

    /// Optional one-way Markdown mirror: point the "MDMirrorFolder" default at
    /// a folder (defaults write com.maxoleary.postit MDMirrorFolder ~/notes)
    /// and every note keeps a readable .md copy there. The JSON stays the
    /// source of truth — ink colors and font sizes don't fit in Markdown — so
    /// edits to the .md files never flow back into the app.
    static let mirrorDir: URL? = {
        guard let path = UserDefaults.standard.string(forKey: "MDMirrorFolder"),
              !path.isEmpty else { return nil }
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath,
                      isDirectory: true)
        try? FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        return url
    }()

    /// Mirror filenames are "<title-slug>-<short id>.md" — readable, and the
    /// id tail keeps them stable across renames (the old slug's file gets
    /// cleaned up on the next save).
    private var mirrorSuffix: String { "-\(id.prefix(6).lowercased()).md" }

    private static func slug(_ s: String) -> String {
        var out = ""
        for ch in s.lowercased() {
            if ch.isLetter || ch.isNumber { out.append(ch) }
            else if !out.isEmpty && !out.hasSuffix("-") { out.append("-") }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "untitled" : String(out.prefix(40))
    }

    /// The note rendered as Markdown: sections become ## headers, text blocks
    /// pass through, and a conjoined note's columns are split by ---.
    private static func markdown(for note: NoteData) -> String {
        note.resolvedColumns.map { col in
            col.compactMap { b -> String? in
                let body = b.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    .components(separatedBy: "\n").map(Bullets.markdownLine).map(Checklist.markdownLine).map(Rule.markdownLine).joined(separator: "\n")
                guard b.kind == .section else { return body.isEmpty ? nil : body }
                let title = b.title.trimmingCharacters(in: .whitespaces)
                let head = "## \(title.isEmpty ? "Untitled section" : title)"
                return body.isEmpty ? head : head + "\n\n" + body
            }.joined(separator: "\n\n")
        }.joined(separator: "\n\n---\n\n") + "\n"
    }

    private func writeMirror(_ note: NoteData) {
        guard let dir = NoteStore.mirrorDir else { return }
        let name = NoteStore.slug(note.text) + mirrorSuffix
        deleteMirror(except: name)
        let file = dir.appendingPathComponent(name)
        try? NoteStore.markdown(for: note)
            .write(to: file, atomically: true, encoding: .utf8)
        NoteStore.ownerOnly(file)
    }

    /// Remove this note's mirror file(s) — all of them on delete, or the
    /// leftovers under an old title after a rename.
    private func deleteMirror(except keep: String? = nil) {
        guard let dir = NoteStore.mirrorDir,
              let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path)
        else { return }
        for f in files where f.hasSuffix(mirrorSuffix) && f != keep {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(f))
        }
    }

    /// Refresh the mirror for every saved note — run at launch so the folder
    /// also covers notes that haven't been edited since mirroring appeared.
    static func mirrorAllSaved() {
        guard mirrorDir != nil else { return }
        for url in noteFiles(sortedBy: .creationDateKey, ascending: true) {
            if let data = try? Data(contentsOf: url),
               let note = try? JSONDecoder().decode(NoteData.self, from: data) {
                NoteStore(id: note.id).writeMirror(note)
            }
        }
    }

    /// Coalesce rapid edits into a single write ~0.4s after activity stops.
    /// Takes a snapshot *closure* rather than a finished note, so the expensive
    /// RTF serialization runs once when the write fires — not on every keystroke.
    func scheduleSave(_ snapshot: @escaping () -> NoteData?) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self, url] in
            guard let note = snapshot() else { return }
            if let data = try? JSONEncoder().encode(note) {
                try? data.write(to: url, options: .atomic)
                NoteStore.ownerOnly(url)
            }
            self?.writeMirror(note)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Flush immediately (on blur/close/quit) and drop any pending debounce.
    func saveNow(_ note: NoteData) {
        pending?.cancel()
        pending = nil
        if let data = try? JSONEncoder().encode(note) {
            try? data.write(to: url, options: .atomic)
            NoteStore.ownerOnly(url)
        }
        writeMirror(note)
    }

    /// Launch cleanup: a blank note's file should never outlive its window,
    /// but past bugs and interrupted sessions (crash, force quit) leave some
    /// behind. Sweep them so "Untitled" ghosts don't pile up in the lists.
    static func deleteBlankSaved() {
        for url in noteFiles(sortedBy: .creationDateKey, ascending: true) {
            guard let data = try? Data(contentsOf: url),
                  let note = try? JSONDecoder().decode(NoteData.self, from: data),
                  note.isBlank else { continue }
            NoteStore(id: note.id).delete()
        }
    }

    /// Remove the file (used when an empty note is closed).
    func delete() {
        pending?.cancel()
        pending = nil
        try? FileManager.default.removeItem(at: url)
        deleteMirror()
    }
}

// MARK: - Bullets

/// Bulleted lines: a glyph-plus-space prefix on the paragraph text and a
/// hanging indent in its paragraph style, so wrapped lines line up under the
/// text rather than the dot. The glyph doubles as the nesting level (• ◦ ▪),
/// which is what lets the plain-text/Markdown side recover the depth.
enum Bullets {
    static let glyphs: [Character] = ["•", "◦", "▪"]
    static var maxLevel: Int { glyphs.count - 1 }

    /// True when the text holds nothing but whitespace and bullet dots — an
    /// "empty" note the user only ever tabbed a bullet into.
    static func isBlank(_ text: String) -> Bool {
        !text.contains { !$0.isWhitespace && !glyphs.contains($0) && !Checklist.glyphs.contains($0) }
    }
    /// Extra left indent per nesting level, in points.
    static let step: CGFloat = 18

    /// Characters that, followed by a space at the start of a line, turn the
    /// line into a bullet.
    static let triggers: Set<Character> = ["-", "*"]

    static func prefix(level: Int) -> String {
        String(glyphs[max(0, min(level, maxLevel))]) + " "
    }

    /// Nesting level of a paragraph that starts with a bullet prefix, or nil.
    static func level(of paragraph: String) -> Int? {
        guard let first = paragraph.first, paragraph.dropFirst().first == " " else { return nil }
        return glyphs.firstIndex(of: first)
    }

    /// Paragraph style for a bullet at `level`: the dot sits at the level's
    /// indent, and every wrapped line starts after the dot.
    static func paragraphStyle(level: Int, font: NSFont) -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        let left = CGFloat(level) * step
        let glyphWidth = (prefix(level: level) as NSString)
            .size(withAttributes: [.font: font]).width
        ps.firstLineHeadIndent = left
        ps.headIndent = left + glyphWidth
        return ps
    }

    /// Markdown for one plain-text line: bullet prefixes become `- ` with two
    /// spaces of indent per level; anything else passes through.
    static func markdownLine(_ line: String) -> String {
        guard let lvl = level(of: line) else { return line }
        return String(repeating: "  ", count: lvl) + "- " + line.dropFirst(2)
    }
}

/// Checklist lines: a paragraph whose first two characters are "☐ " (to do)
/// or "☑ " (done). Same storage trick as bullets, so a box round-trips
/// through RTF, undo, and the pasteboard with no new fields, and flipping
/// done / not done is a one-character replace.
enum Checklist {
    static let todo: Character = "☐"
    static let done: Character = "☑"
    static let glyphs: [Character] = [todo, done]

    /// Done state of a paragraph that starts with a checklist prefix, or nil.
    static func state(of paragraph: String) -> Bool? {
        guard let first = paragraph.first, paragraph.dropFirst().first == " ",
              glyphs.contains(first) else { return nil }
        return first == done
    }

    static func prefix(done: Bool) -> String {
        String(done ? Self.done : todo) + " "
    }

    /// Paragraph style for a checklist line: wrapped lines start after the box.
    static func paragraphStyle(font: NSFont) -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        ps.firstLineHeadIndent = 0
        ps.headIndent = (prefix(done: false) as NSString).size(withAttributes: [.font: font]).width
        return ps
    }

    /// Markdown for one plain-text line: `☐ x` → `- [ ] x`, `☑ x` → `- [x] x`;
    /// anything else passes through.
    static func markdownLine(_ line: String) -> String {
        guard let done = state(of: line) else { return line }
        return (done ? "- [x] " : "- [ ] ") + line.dropFirst(2)
    }

    /// Enumerate every checklist paragraph of `ns` that touches `range`
    /// (widened to full paragraphs first, so a partial redraw still finds
    /// the paragraph start). Calls `body` with the paragraph range and its
    /// done state.
    static func enumerateLines(in ns: NSString, touching range: NSRange,
                               _ body: (NSRange, Bool) -> Void) {
        let scope = ns.paragraphRange(for: range)
        withoutActuallyEscaping(body) { body in
            ns.enumerateSubstrings(in: scope, options: [.byParagraphs, .substringNotRequired]) { _, _, para, _ in
                guard para.length >= 2 else { return }
                let head = ns.substring(with: NSRange(location: para.location, length: 2))
                if let done = state(of: head) { body(para, done) }
            }
        }
    }
}

/// What finishes a word for sentence auto-capitalization (Return is handled
/// separately). Shared by the body blocks and the section titles.
let sentenceTerminators: Set<Character> = [" ", ".", ",", "!", "?", ";", ":", ")"]

/// A horizontal rule. Typing `---` on its own line and then a space swaps
/// the dashes for one marker character plus a short paragraph style. The
/// layout manager hides the marker and paints the line; the character is
/// what round-trips through RTF, undo, and the pasteboard.
enum Rule {
    /// BOX DRAWINGS LIGHT HORIZONTAL. One character, so one backspace removes
    /// the whole rule. Not something anyone types.
    static let marker: Character = "\u{2500}"
    static let markerString = String(marker)
    /// Glyph band. The stroke sits in the middle of this; the gaps sit above
    /// and below so the line doesn't touch the text.
    static let band: CGFloat = 8
    static let gap: CGFloat = 10

    static func isMarkerLine(_ paragraph: String) -> Bool {
        paragraph.trimmingCharacters(in: .whitespacesAndNewlines) == markerString
    }

    static func paragraphStyle() -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        ps.minimumLineHeight = band
        ps.maximumLineHeight = band
        ps.paragraphSpacingBefore = gap
        ps.paragraphSpacing = gap
        return ps
    }

    /// A paragraph still carrying the rule's metrics after the marker is gone
    /// (the style sticks to whatever replaced it). Those get reset.
    static func hasRuleMetrics(_ ps: NSParagraphStyle?) -> Bool {
        guard let ps else { return false }
        return abs(ps.minimumLineHeight - band) < 0.2
            && abs(ps.maximumLineHeight - band) < 0.2
            && abs(ps.paragraphSpacingBefore - gap) < 0.2
    }

    static func enumerate(in ns: NSString, _ body: (NSRange) -> Void) {
        let full = NSRange(location: 0, length: ns.length)
        guard full.length > 0 else { return }
        withoutActuallyEscaping(body) { body in
            ns.enumerateSubstrings(in: full, options: [.byParagraphs, .substringNotRequired]) { _, _, para, _ in
                if isMarkerLine(ns.substring(with: para)) { body(para) }
            }
        }
    }

    /// What a space turns into a rule: three hyphens, or the single em dash
    /// macOS smart-dashes substitutes for them.
    static func isTriggerLine(_ paragraph: String) -> Bool {
        let core = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        return core == "---" || core == "\u{2014}"
    }

    /// The marker line reads as a markdown rule in the mirror.
    static func markdownLine(_ line: String) -> String {
        isMarkerLine(line) ? "---" : line
    }

    /// Stroke profile. The middle `plateau` share of the line is full
    /// brightness and full thickness; outside it both fall away with 1 - u²,
    /// slowly at first and fast at the very ends. The lavish preview page
    /// (.lavish/rule-and-x.html) draws the same curve from the same numbers.
    static let plateau: CGFloat = 0.25
    static let thickness: CGFloat = 2

    /// 0…1 across the line → 0…1 brightness/thickness.
    static func weight(_ x: CGFloat) -> CGFloat {
        let d = abs(x - 0.5) * 2                      // 0 at the middle, 1 at an end
        guard d > plateau else { return 1 }
        let u = (d - plateau) / (1 - plateau)
        return max(0, 1 - u * u)
    }

    /// The rule in the ink it was typed with: `rect.height` is the thickness
    /// at the middle, the lens outline and the alpha both follow `weight`.
    static func draw(in rect: NSRect, color: NSColor) {
        guard rect.width > 1, rect.height > 0,
              let ctx = NSGraphicsContext.current?.cgContext else { return }
        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        let n = 48
        let midY = rect.midY
        let half = rect.height / 2
        func x(_ i: Int) -> CGFloat { rect.minX + rect.width * CGFloat(i) / CGFloat(n) }
        func w(_ i: Int) -> CGFloat { weight(CGFloat(i) / CGFloat(n)) }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x(0), y: midY + half * w(0)))
        for i in 1...n { path.addLine(to: CGPoint(x: x(i), y: midY + half * w(i))) }
        for i in stride(from: n, through: 0, by: -1) { path.addLine(to: CGPoint(x: x(i), y: midY - half * w(i))) }
        path.closeSubpath()
        var colors: [CGColor] = []
        var locs: [CGFloat] = []
        for i in 0...n {
            colors.append(rgb.withAlphaComponent(Style.rulePeakAlpha * w(i)).cgColor)
            locs.append(CGFloat(i) / CGFloat(n))
        }
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors as CFArray, locations: locs) else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(gradient,
                               start: CGPoint(x: rect.minX, y: midY),
                               end: CGPoint(x: rect.maxX, y: midY),
                               options: [])
        ctx.restoreGState()
    }
}

// Box painting adapted from PasteList by Zhan Li (github.com/Zhan-Li/pastelist), MIT License.
/// Paints a real checkbox where a paragraph starts with ☐ / ☑. The character
/// stays in the text (its glyph is made transparent with a temporary
/// attribute by `GrowingTextView.refreshChecklistLook`); only its pixels are
/// replaced, so undo, RTF, and the pasteboard never see the drawing.
final class ChecklistLayoutManager: NSLayoutManager {
    /// Where the box for the marker at `charIndex` is drawn, in text view
    /// coordinates before the text container origin is applied. Sized from
    /// the character's own font and kept inside the glyph's own advance.
    func boxRect(forMarkerAt charIndex: Int) -> NSRect? {
        guard let storage = textStorage, charIndex < storage.length else { return nil }
        let g = glyphRange(forCharacterRange: NSRange(location: charIndex, length: 1), actualCharacterRange: nil)
        guard g.length > 0, let container = textContainer(forGlyphAt: g.location, effectiveRange: nil) else { return nil }
        let font = (storage.attribute(.font, at: charIndex, effectiveRange: nil) as? NSFont)
            ?? Style.noteFont(Style.defaultFont)
        let lineRect = lineFragmentRect(forGlyphAt: g.location, effectiveRange: nil)
        let baseline = lineRect.minY + location(forGlyphAt: g.location).y
        let glyphRect = boundingRect(forGlyphRange: g, in: container)
        let side = min(glyphRect.width, font.capHeight * 1.35).rounded()
        guard side > 0 else { return nil }
        let capMid = baseline - font.capHeight / 2
        return NSRect(x: (glyphRect.midX - side / 2).rounded(), y: (capMid - side / 2).rounded(),
                      width: side, height: side)
    }

    /// Not done: a white rounded outline. Done: the same shape as one solid
    /// block of the dimmed "done" grey. No checkmark.
    static func drawBox(in rect: NSRect, done: Bool) {
        let radius = rect.width * 0.28
        if done {
            Style.doneColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        } else {
            let box = NSBezierPath(roundedRect: rect.insetBy(dx: 0.8, dy: 0.8), xRadius: radius, yRadius: radius)
            box.lineWidth = 1.6
            Style.textColor.setStroke()
            box.stroke()
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        Checklist.enumerateLines(in: storage.string as NSString, touching: chars) { para, done in
            guard var rect = boxRect(forMarkerAt: para.location) else { return }
            rect.origin.x += origin.x
            rect.origin.y += origin.y
            Self.drawBox(in: rect, done: done)
        }
        drawRules(forGlyphRange: glyphsToShow, at: origin)
    }

    /// The marker glyph is clear (see `GrowingTextView.refreshRuleLook`).
    /// Paint the stroke across the whole line, centered on the glyph band.
    private func drawRules(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let ns = storage.string as NSString
        guard ns.length > 0 else { return }
        let scope = ns.paragraphRange(for: chars)
        let scale = (firstTextView?.window?.backingScaleFactor
                     ?? NSScreen.main?.backingScaleFactor) ?? 2
        ns.enumerateSubstrings(in: scope, options: [.byParagraphs, .substringNotRequired]) { _, _, para, _ in
            guard Rule.isMarkerLine(ns.substring(with: para)) else { return }
            let marker = NSRange(location: para.location, length: 1)
            let g = self.glyphRange(forCharacterRange: marker, actualCharacterRange: nil)
            guard g.length > 0 else { return }
            let frag = self.lineFragmentRect(forGlyphAt: g.location, effectiveRange: nil)
            let used = self.lineFragmentUsedRect(forGlyphAt: g.location, effectiveRange: nil)
            guard frag.width > 1, used.height > 0 else { return }
            let h = Rule.thickness
            var y = ((used.midY - h / 2) * scale).rounded() / scale
            y = min(max(y, used.minY), max(used.minY, used.maxY - h))
            let color = (storage.attribute(.foregroundColor, at: para.location, effectiveRange: nil) as? NSColor)
                ?? Style.textColor
            Rule.draw(in: NSRect(x: frag.minX + origin.x, y: y + origin.y,
                                 width: frag.width, height: h), color: color)
        }
    }
}

// MARK: - Welcome note

/// The note a fresh install opens with: a short tour of Postit, written as a
/// real note so every shortcut it lists can be tried on the spot (the math
/// section really does compute). Seeded exactly once — the flag means that
/// deleting all your notes later gives you a blank one, not this again.
enum WelcomeNote {
    private static let seededKey = "DidSeedWelcomeNote"
    private static let size = NSSize(width: 764, height: 800)

    /// The welcome note, saved to disk so it survives a quit, or nil if this
    /// install has already been given one.
    static func makeIfNeeded() -> NoteData? {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: seededKey) else { return nil }
        defaults.set(true, forKey: seededKey)
        return make()
    }

    /// A fresh copy of the tour, saved like any other note. The menu bar's
    /// "Welcome note" item opens one of these whenever you want it back.
    static func make() -> NoteData {
        let note = NoteData(id: UUID().uuidString,
                            text: "Welcome to Postit",
                            fontSize: Style.defaultFont,
                            frame: centeredFrame(),
                            blocks: blocks())
        NoteStore(id: note.id).saveNow(note)
        return note
    }

    /// Centered on the main screen at a size that fits the tour — the note is
    /// built at Style.defaultSize otherwise, which is a touch small for this.
    private static func centeredFrame() -> [CGFloat] {
        guard let vis = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return [] }
        return [vis.midX - size.width / 2, vis.midY - size.height / 2, size.width, size.height]
    }

    /// A run of body text in one ink (nil = the default white).
    private typealias Run = (text: String, ink: NSColor?)

    private static func ink(_ trigger: Character) -> NSColor? { Style.ink(for: trigger)?.color }

    /// One block's body, encoded as base64 RTF exactly the way a typed block
    /// saves — so the welcome note loads through the same path as any other.
    private static func body(_ runs: [Run]) -> Block {
        let attr = NSMutableAttributedString()
        let font = Style.noteFont(Style.defaultFont)
        for run in runs {
            attr.append(NSAttributedString(string: run.text,
                                           attributes: [.font: font,
                                                        .foregroundColor: run.ink ?? Style.textColor]))
        }
        let whole = NSRange(location: 0, length: attr.length)
        return Block(kind: .text,
                     rtf: attr.rtf(from: whole, documentAttributes: [:])?.base64EncodedString(),
                     text: attr.string)
    }

    private static func section(_ title: String, collapsed: Bool = true, _ runs: [Run]) -> Block {
        var block = body(runs)
        block.kind = .section
        block.title = title
        block.collapsed = collapsed
        return block
    }

    private static func blocks() -> [Block] {
        [
            body([("""
                   Welcome to Postit

                   Notes that sit on your desktop. Everything below is live, so try it right here.
                   """, nil)]),

            section("Shortcuts", collapsed: false, [
                ("This box is a section. Click its title to fold it, drag the title to move it.\n\n", nil),
                ("Type the same capital letter twice in a row. Both letters vanish and the action happens.\n\n", nil),
                ("Shift + ", nil), ("RR", ink("R")), ("   red ink\n", nil),
                ("Shift + ", nil), ("GG", ink("G")), ("   green ink\n", nil),
                ("Shift + ", nil), ("BB", ink("B")), ("   blue ink\n", nil),
                ("Shift + WW   back to white\n", nil),
                ("Shift + ##   a new section\n", nil),
                ("- ␣   start a bullet list (Tab / Shift+Tab nest it, Enter on an empty bullet ends it)\n", nil),
                ("[]␣   checkbox (click the box to tick it off)\n", nil),
                ("--- then Enter   a horizontal line\n", nil),
                ("""
                 Cmd+Shift+L / Cmd+Shift+D   checklist on / off, mark done
                 Cmd+= / Cmd+-   bigger / smaller text (Shift+↑/↓ does it at the cursor)
                 Cmd+N / Cmd+T   new note
                 Cmd+W   close this note (it stays saved)
                 Cmd+S   show or hide the sidebar
                 Cmd+Z / Cmd+Shift+Z   undo / redo
                 Cmd+Q   quit
                 """, nil),
            ]),

            section("Debrief meeting transcript", collapsed: false, [("""
                                  Click the speech bubble in the toolbar (or Start \
                                  meeting in the menu bar) to record a meeting. When \
                                  you stop, the notes and the full transcript land \
                                  here as a new sticky.

                                  Needs Whisper, a free companion app: \
                                  github.com/MaxOLeary/whisper. Until it's installed \
                                  the bubble stays hidden.
                                  """, nil)]),

            section("Math mode", [("""
                                   Put :math on its own line and everything under it \
                                   becomes a live calculator.
                                   :math
                                   2 + 2
                                   100 + 15%
                                   13lb kg
                                   72f to c
                                   25 eur in usd
                                   price = 40
                                   price + 8.5%
                                   :end
                                   """, nil)]),

            section("Notes & windows", [("""
                                         Every note has a drawer on its left edge. Grab \
                                         the pill in the left margin to slide out a list \
                                         of all your notes: click one to open it, drag \
                                         to reorder, two-finger swipe left to delete. \
                                         Esc tucks it away.

                                         Drag one note onto another's edge and hold for a \
                                         moment: the edge glows, and letting go merges them \
                                         into side-by-side columns. Grab the pill at a \
                                         column's top-right corner to pull it back out into \
                                         its own note.

                                         Click a note to bring it forward, click another \
                                         app to send it behind, same stacking as any \
                                         other window.

                                         The menu-bar icon lists every note you've saved. \
                                         Click one to reopen it, or the ✕ to delete it. \
                                         This tour lives there too, under Welcome note.
                                         """, nil)]),
        ]
    }
}

// MARK: - Math engine

/// Antinote-style ":math" mode. A line consisting of ":math" turns the lines
/// below it (within that text block) into a live calculator: arithmetic,
/// colloquial percentages, unit and currency conversions ("13lb kg",
/// "25 eur in usd"), and variables ("price = 40"). ":end" turns it off.
/// Everything here is a pure function over a block's plain text — results are
/// display strings the text view paints after each line; they never enter the
/// document, so saved notes, undo, copy, and the Markdown mirror are untouched.
/// Lines that don't compute get no annotation, never an error — they're notes.
enum MathEngine {

    struct LineResult: Equatable {
        let lineRange: NSRange      // the line's character range (no newline)
        let display: String         // e.g. "= 5.897 kg"
    }

    /// One top-down pass over a block's text: tracks :math/:end state and the
    /// variables defined so far, returns a result per line that computes.
    static func results(for text: String) -> [LineResult] {
        let ns = text as NSString
        var out: [LineResult] = []
        var mathOn = false
        var vars: [String: Double] = [:]
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length),
                               options: .byLines) { sub, range, _, _ in
            guard let line = sub else { return }
            let mode = line.trimmingCharacters(in: .whitespaces).lowercased()
            if mode == ":math" { mathOn = true; return }
            if mode == ":end"  { mathOn = false; return }
            guard mathOn, let display = evaluate(line: line, vars: &vars) else { return }
            out.append(LineResult(lineRange: range, display: display))
        }
        return out
    }

    // MARK: line dispatch

    private static func evaluate(line raw: String, vars: inout [String: Double]) -> String? {
        var line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return nil }

        // Assignment: "name : expr" / "name = expr" (name = letters + spaces).
        // The RHS may itself be a conversion; the variable stores the number.
        if let a = assignment(in: line) {
            let toks = tokenize(a.rhs)
            guard !toks.isEmpty else { return nil }
            if let conv = convert(toks) {
                vars[a.name] = conv.value
                return display(conv.value, unit: conv.unit, currency: conv.currency)
            }
            if let v = parse(toks, vars: vars) {
                vars[a.name] = v
                return display(v)
            }
            return nil
        }

        // A trailing "=" is an explicit ask: words get stripped so prose
        // like "add 15 and 27 =" still computes (Antinote behavior).
        var prose = false
        if line.hasSuffix("=") {
            prose = true
            line = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
        }

        var toks = tokenize(line)
        guard !toks.isEmpty else { return nil }
        if prose {
            toks = toks.filter {
                if case .word(let w) = $0 { return isMeaningful(w, vars: vars) }
                return true
            }
            guard !toks.isEmpty else { return nil }
        }

        // Unit / currency conversion — must consume the whole line.
        if let conv = convert(toks) {
            return display(conv.value, unit: conv.unit, currency: conv.currency)
        }

        // A bare number is a quantity in a note, not a question — skip it
        // unless the user asked with a trailing "=".
        if !prose, toks.count == 1, case .num = toks[0] { return nil }

        if let v = parse(toks, vars: vars) { return display(v) }

        // Prose stripping can leave orphan numbers ahead of the real math
        // ("bought 3 coffees … 3 * 4.5 ="). Retry from each later token until
        // a suffix parses whole.
        if prose {
            for start in 1..<toks.count {
                if let v = parse(Array(toks[start...]), vars: vars) { return display(v) }
            }
        }
        return nil
    }

    private static let assignRegex = try! NSRegularExpression(
        pattern: "^([A-Za-z][A-Za-z ]*?)\\s*[:=]\\s*(\\S.*)$")

    private static func assignment(in line: String) -> (name: String, rhs: String)? {
        let ns = line as NSString
        guard let m = assignRegex.firstMatch(
            in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let name = ns.substring(with: m.range(at: 1))
            .trimmingCharacters(in: .whitespaces).lowercased()
        guard !name.isEmpty else { return nil }
        return (name, ns.substring(with: m.range(at: 2)))
    }

    /// Whether a word should survive prose stripping: functions, constants,
    /// conversion keywords, units, currencies, and (parts of) variable names.
    private static func isMeaningful(_ w: String, vars: [String: Double]) -> Bool {
        if functions.contains(w) || w == "pi" || w == "e" { return true }
        if w == "of" || w == "in" || w == "to" { return true }
        if unitTable[w] != nil || tempKind(w) != nil { return true }
        if currencySymbols.contains(w) || CurrencyRates.shared.code(for: w) != nil { return true }
        return vars.keys.contains { $0 == w || $0.split(separator: " ").map(String.init).contains(w) }
    }

    // MARK: tokenizer

    private enum Token: Equatable {
        case num(Double)
        case op(Character)          // + - * / ^ √ ∛ (x, ×, ÷, ** normalized)
        case lparen, rparen
        case percent, bang
        case word(String)           // lowercased: unit, function, variable,
                                    // keyword (of/in/to), or currency symbol
    }

    private static func tokenize(_ s: String) -> [Token] {
        var out: [Token] = []
        let chars = Array(s)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            // Number: digits with thousands commas and one decimal point.
            if c.isNumber || (c == "." && i + 1 < chars.count && chars[i + 1].isNumber) {
                var digits = ""
                var seenDot = false
                while i < chars.count {
                    let d = chars[i]
                    if d.isNumber { digits.append(d); i += 1 }
                    else if d == ",", !digits.isEmpty,
                            i + 1 < chars.count, chars[i + 1].isNumber { i += 1 }
                    else if d == ".", !seenDot,
                            i + 1 < chars.count, chars[i + 1].isNumber {
                        seenDot = true; digits.append(d); i += 1
                    }
                    else { break }
                }
                out.append(.num(Double(digits) ?? 0))
                continue
            }
            // Word: letters plus trailing digits (m2, log2, floz…). A lone
            // "x" is multiplication, not a word.
            if c.isLetter {
                var w = ""
                while i < chars.count, chars[i].isLetter { w.append(chars[i]); i += 1 }
                while i < chars.count, chars[i].isNumber { w.append(chars[i]); i += 1 }
                let lower = w.lowercased()
                out.append(lower == "x" ? .op("*") : .word(lower))
                continue
            }
            switch c {
            case "+", "-", "^": out.append(.op(c))
            case "*":
                if i + 1 < chars.count, chars[i + 1] == "*" { i += 1; out.append(.op("^")) }
                else { out.append(.op("*")) }
            case "×": out.append(.op("*"))
            case "/", "÷": out.append(.op("/"))
            case "√", "∛": out.append(.op(c))
            case "(": out.append(.lparen)
            case ")": out.append(.rparen)
            case "%": out.append(.percent)
            case "!": out.append(.bang)
            case "\"", "'", "$", "€", "£", "¥", "₹": out.append(.word(String(c)))
            default: break      // stray punctuation is just skipped
            }
            i += 1
        }
        return out
    }

    // MARK: parser

    private struct MathErr: Error {}

    /// A parsed value plus whether it was written as a percentage — "15%"
    /// stays tagged so "100 + 15%" can mean 115 while "15% of 80" means 12.
    private struct PValue { var v: Double; var pct: Bool }

    private static func parse(_ toks: [Token], vars: [String: Double]) -> Double? {
        guard !toks.isEmpty else { return nil }
        var p = Parser(toks: toks, vars: vars)
        guard let val = try? p.expression(), p.i == toks.count else { return nil }
        let v = Parser.value(val)
        return v.isFinite ? v : nil
    }

    private struct Parser {
        let toks: [Token]
        let vars: [String: Double]
        var i = 0

        var peek: Token? { i < toks.count ? toks[i] : nil }
        mutating func advance() -> Token? {
            guard i < toks.count else { return nil }
            defer { i += 1 }
            return toks[i]
        }

        static func value(_ p: PValue) -> Double { p.pct ? p.v / 100 : p.v }

        mutating func expression() throws -> PValue {
            var lhs = try term()
            while let t = peek, t == .op("+") || t == .op("-") {
                i += 1
                let rhs = try term()
                let sign: Double = t == .op("+") ? 1 : -1
                if rhs.pct && !lhs.pct {
                    // Colloquial: "100 + 15%" adds 15 percent OF the left side.
                    lhs = PValue(v: lhs.v * (1 + sign * rhs.v / 100), pct: false)
                } else {
                    lhs = PValue(v: Parser.value(lhs) + sign * Parser.value(rhs), pct: false)
                }
            }
            return lhs
        }

        mutating func term() throws -> PValue {
            var lhs = try power()
            loop: while let t = peek {
                switch t {
                case .op("*"), .word("of"):
                    i += 1
                    lhs = PValue(v: Parser.value(lhs) * Parser.value(try power()), pct: false)
                case .op("/"):
                    i += 1
                    let d = Parser.value(try power())
                    guard d != 0 else { throw MathErr() }
                    lhs = PValue(v: Parser.value(lhs) / d, pct: false)
                default: break loop
                }
            }
            return lhs
        }

        mutating func power() throws -> PValue {
            let base = try unary()
            if peek == .op("^") {
                i += 1
                let r = pow(Parser.value(base), Parser.value(try power()))
                guard r.isFinite else { throw MathErr() }
                return PValue(v: r, pct: false)
            }
            return base
        }

        mutating func unary() throws -> PValue {
            switch peek {
            case .op("-"):
                i += 1
                var p = try unary()
                p.v = -p.v
                return p
            case .op("√"):
                i += 1
                let x = Parser.value(try unary())
                guard x >= 0 else { throw MathErr() }
                return PValue(v: x.squareRoot(), pct: false)
            case .op("∛"):
                i += 1
                return PValue(v: cbrt(Parser.value(try unary())), pct: false)
            default:
                return try postfix()
            }
        }

        mutating func postfix() throws -> PValue {
            var p = try primary()
            while let t = peek {
                if t == .bang {
                    var bangs = 0
                    while peek == .bang { bangs += 1; i += 1 }
                    guard bangs <= 2 else { throw MathErr() }
                    p = PValue(v: try MathEngine.factorial(Parser.value(p),
                                                           step: bangs == 2 ? 2 : 1),
                               pct: false)
                } else if t == .percent {
                    i += 1
                    p.pct = true
                } else { break }
            }
            return p
        }

        mutating func primary() throws -> PValue {
            // Variables first (greedy longest multi-word name), so a user's
            // name always beats a same-named function or constant.
            if let v = variable() { return PValue(v: v, pct: false) }
            switch advance() {
            case .num(let n):
                return PValue(v: n, pct: false)
            case .lparen:
                let e = try expression()
                guard advance() == .rparen else { throw MathErr() }
                return PValue(v: Parser.value(e), pct: false)
            case .word(let w):
                if w == "pi" { return PValue(v: .pi, pct: false) }
                if w == "e"  { return PValue(v: M_E, pct: false) }
                if MathEngine.functions.contains(w) {
                    guard advance() == .lparen else { throw MathErr() }
                    let e = try expression()
                    guard advance() == .rparen else { throw MathErr() }
                    return PValue(v: try MathEngine.apply(w, Parser.value(e)), pct: false)
                }
                throw MathErr()
            default:
                throw MathErr()
            }
        }

        /// Greedy longest run of word tokens matching a variable name.
        private mutating func variable() -> Double? {
            var words: [String] = []
            var j = i
            while j < toks.count, words.count < 4, case .word(let w) = toks[j] {
                words.append(w); j += 1
            }
            while !words.isEmpty {
                if let v = vars[words.joined(separator: " ")] {
                    i += words.count
                    return v
                }
                words.removeLast()
            }
            return nil
        }
    }

    private static let functions: Set<String> =
        ["sqrt", "cbrt", "log", "log2", "ln", "ceil", "floor", "abs", "round"]

    private static func apply(_ fn: String, _ x: Double) throws -> Double {
        switch fn {
        case "sqrt":  guard x >= 0 else { throw MathErr() }; return x.squareRoot()
        case "cbrt":  return cbrt(x)
        case "log":   guard x > 0 else { throw MathErr() }; return log10(x)
        case "log2":  guard x > 0 else { throw MathErr() }; return Foundation.log2(x)
        case "ln":    guard x > 0 else { throw MathErr() }; return Foundation.log(x)
        case "ceil":  return Foundation.ceil(x)
        case "floor": return Foundation.floor(x)
        case "abs":   return Swift.abs(x)
        case "round": return x.rounded()
        default:      throw MathErr()
        }
    }

    /// n! (step 1) or n!! (step 2) for non-negative integers up to 170.
    private static func factorial(_ x: Double, step: Int) throws -> Double {
        guard x >= 0, x <= 170, Swift.abs(x.rounded() - x) < 1e-9 else { throw MathErr() }
        var n = Int(x.rounded())
        var r = 1.0
        while n > 1 { r *= Double(n); n -= step }
        return r
    }

    // MARK: units & conversion

    private struct UnitDef { let cat: Int; let factor: Double; let display: String }

    private static let unitTable: [String: UnitDef] = {
        var t: [String: UnitDef] = [:]
        func add(_ cat: Int, _ factor: Double, _ display: String, _ names: [String]) {
            for n in names { t[n] = UnitDef(cat: cat, factor: factor, display: display) }
        }
        // length — base meter
        add(0, 0.001,    "mm", ["mm", "millimeter", "millimeters"])
        add(0, 0.01,     "cm", ["cm", "centimeter", "centimeters"])
        add(0, 1,        "m",  ["m", "meter", "meters", "metre", "metres"])
        add(0, 1000,     "km", ["km", "kilometer", "kilometers"])
        add(0, 0.0254,   "in", ["in", "inch", "inches", "\""])
        add(0, 0.3048,   "ft", ["ft", "foot", "feet", "'"])
        add(0, 0.9144,   "yd", ["yd", "yard", "yards"])
        add(0, 1609.344, "mi", ["mi", "mile", "miles"])
        // mass — base kilogram
        add(1, 1e-6,           "mg", ["mg"])
        add(1, 0.001,          "g",  ["g", "gram", "grams"])
        add(1, 1,              "kg", ["kg", "kilogram", "kilograms", "kilo", "kilos"])
        add(1, 1000,           "t",  ["t", "tonne", "tonnes", "ton", "tons"])
        add(1, 0.028349523125, "oz", ["oz", "ounce", "ounces"])
        add(1, 0.45359237,     "lb", ["lb", "lbs", "pound", "pounds"])
        add(1, 6.35029318,     "st", ["st", "stone", "stones"])
        // volume — base liter
        add(2, 0.001,            "ml",   ["ml", "milliliter", "milliliters"])
        add(2, 1,                "l",    ["l", "liter", "liters", "litre", "litres"])
        add(2, 1000,             "m3",   ["m3"])
        add(2, 0.00492892159375, "tsp",  ["tsp", "teaspoon", "teaspoons"])
        add(2, 0.01478676478125, "tbsp", ["tbsp", "tablespoon", "tablespoons"])
        add(2, 0.0295735295625,  "floz", ["floz"])
        add(2, 0.2365882365,     "cup",  ["cup", "cups"])
        add(2, 0.473176473,      "pt",   ["pt", "pint", "pints"])
        add(2, 0.946352946,      "qt",   ["qt", "quart", "quarts"])
        add(2, 3.785411784,      "gal",  ["gal", "gallon", "gallons"])
        // area — base square meter
        add(3, 1e-6,         "mm2",  ["mm2"])
        add(3, 1e-4,         "cm2",  ["cm2"])
        add(3, 1,            "m2",   ["m2"])
        add(3, 1e6,          "km2",  ["km2"])
        add(3, 1e4,          "ha",   ["ha", "hectare", "hectares"])
        add(3, 0.00064516,   "in2",  ["in2"])
        add(3, 0.09290304,   "ft2",  ["ft2"])
        add(3, 4046.8564224, "acre", ["acre", "acres"])
        // time — base second
        add(4, 1,      "sec", ["sec", "secs", "second", "seconds"])
        add(4, 60,     "min", ["min", "mins", "minute", "minutes"])
        add(4, 3600,   "hr",  ["hr", "hrs", "h", "hour", "hours"])
        add(4, 86400,  "day", ["day", "days"])
        add(4, 604800, "wk",  ["wk", "week", "weeks"])
        // speed — base meter/second
        add(5, 0.44704,       "mph", ["mph"])
        add(5, 0.2777777778,  "kph", ["kph", "kmh"])
        add(5, 0.5144444444,  "kn",  ["kn", "knot", "knots"])
        return t
    }()

    private static func tempKind(_ w: String) -> Character? {
        switch w {
        case "c", "celsius":    return "c"
        case "f", "fahrenheit": return "f"
        case "k", "kelvin":     return "k"
        default:                return nil
        }
    }

    private static func tempConvert(_ v: Double, _ from: Character, _ to: Character) -> Double {
        let kelvin: Double
        switch from {
        case "c": kelvin = v + 273.15
        case "f": kelvin = (v - 32) * 5 / 9 + 273.15
        default:  kelvin = v
        }
        switch to {
        case "c": return kelvin - 273.15
        case "f": return (kelvin - 273.15) * 9 / 5 + 32
        default:  return kelvin
        }
    }

    private static let currencySymbols: Set<String> = ["$", "€", "£", "¥", "₹"]

    private struct Conversion { let value: Double; let unit: String; let currency: Bool }

    /// Match "<amount><unit> [in|to] <unit>" (or "$<amount> to <code>") over
    /// the whole token list, or nil. A middle "in"/"to" is the keyword; "in"
    /// in unit position is the inch.
    private static func convert(_ toks: [Token]) -> Conversion? {
        func word(_ t: Token) -> String? { if case .word(let w) = t { return w }; return nil }
        func num(_ t: Token) -> Double? { if case .num(let n) = t { return n }; return nil }
        var amount: Double?, from: String?, to: String?
        if toks.count == 3, let a = num(toks[0]), let u1 = word(toks[1]), let u2 = word(toks[2]) {
            (amount, from, to) = (a, u1, u2)
        } else if toks.count == 3, let s = word(toks[0]), currencySymbols.contains(s),
                  let a = num(toks[1]), let u2 = word(toks[2]) {
            (amount, from, to) = (a, s, u2)
        } else if toks.count == 4, let a = num(toks[0]), let u1 = word(toks[1]),
                  let kw = word(toks[2]), kw == "in" || kw == "to", let u2 = word(toks[3]) {
            (amount, from, to) = (a, u1, u2)
        } else if toks.count == 4, let s = word(toks[0]), currencySymbols.contains(s),
                  let a = num(toks[1]), let kw = word(toks[2]), kw == "in" || kw == "to",
                  let u2 = word(toks[3]) {
            (amount, from, to) = (a, s, u2)
        }
        guard let v = amount, let f = from, let t = to else { return nil }
        return convertValue(v, from: f, to: t)
    }

    private static func convertValue(_ v: Double, from: String, to: String) -> Conversion? {
        if let a = tempKind(from), let b = tempKind(to) {
            let disp = b == "c" ? "°C" : b == "f" ? "°F" : "K"
            return Conversion(value: tempConvert(v, a, b), unit: disp, currency: false)
        }
        if let a = unitTable[from], let b = unitTable[to], a.cat == b.cat {
            return Conversion(value: v * a.factor / b.factor, unit: b.display, currency: false)
        }
        let cr = CurrencyRates.shared
        if let a = cr.code(for: from), let b = cr.code(for: to),
           let out = cr.convert(v, from: a, to: b) {
            return Conversion(value: out, unit: b, currency: true)
        }
        return nil
    }

    // MARK: formatting

    private static let plainFmt: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.maximumFractionDigits = 3
        return f
    }()

    private static let moneyFmt: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.usesGroupingSeparator = true
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    private static func display(_ v: Double, unit: String? = nil,
                                currency: Bool = false) -> String? {
        guard v.isFinite else { return nil }
        var s: String
        if currency {
            s = moneyFmt.string(from: NSNumber(value: v)) ?? String(v)
        } else if v != 0, Swift.abs(v) < 0.001 {
            s = String(format: "%g", v)     // tiny values would round to "0"
        } else {
            s = plainFmt.string(from: NSNumber(value: v)) ?? String(v)
        }
        if let u = unit { s += " " + u }
        return "= " + s
    }
}

/// Daily exchange rates for the math engine's currency conversions: base-USD
/// rates from open.er-api.com, fetched at most once per 24h and cached to
/// Application Support/Postit/rates.json so conversions keep working offline.
/// No cache and no network just means currency lines show no result.
final class CurrencyRates {
    static let shared = CurrencyRates()
    static let didUpdate = Notification.Name("PostitCurrencyRatesDidUpdate")

    private struct Cache: Codable { let fetchedAt: Date; let rates: [String: Double] }
    private static let cacheURL = NoteStore.dir.deletingLastPathComponent()
        .appendingPathComponent("rates.json")
    private static let symbols = ["$": "USD", "€": "EUR", "£": "GBP", "¥": "JPY", "₹": "INR"]

    private(set) var rates: [String: Double]?
    private var fetchedAt: Date?
    private var fetching = false

    init() {
        if let data = try? Data(contentsOf: CurrencyRates.cacheURL),
           let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            rates = cache.rates
            fetchedAt = cache.fetchedAt
        }
    }

    /// Fetch fresh rates unless the cache is under a day old. Fire-and-forget:
    /// a failure just leaves the cached (or absent) rates in place.
    func refreshIfStale() {
        if fetching { return }
        // A cache stamped in the future (clock skew, a restored backup) used to
        // satisfy "under a day old" forever and wedge the rates permanently.
        if let t = fetchedAt, rates != nil {
            let age = Date().timeIntervalSince(t)
            if age >= 0, age < 24 * 3600 { return }
        }
        guard let url = URL(string: "https://open.er-api.com/v6/latest/USD") else { return }
        fetching = true
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            var parsed: [String: Double]?
            if let data = data,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               (obj["result"] as? String) == "success",
               let raw = obj["rates"] as? [String: Any] {
                parsed = raw.compactMapValues { ($0 as? NSNumber)?.doubleValue }
            }
            DispatchQueue.main.async {
                self?.fetching = false
                guard let rates = parsed, !rates.isEmpty else { return }
                self?.rates = rates
                self?.fetchedAt = Date()
                if let data = try? JSONEncoder().encode(Cache(fetchedAt: Date(), rates: rates)) {
                    try? data.write(to: CurrencyRates.cacheURL, options: .atomic)
                }
                NotificationCenter.default.post(name: CurrencyRates.didUpdate, object: nil)
            }
        }.resume()
    }

    /// "usd"/"$" → "USD"; nil for anything that isn't a known currency.
    func code(for token: String) -> String? {
        if let c = CurrencyRates.symbols[token] { return c }
        let up = token.uppercased()
        guard up.count == 3, up.allSatisfy({ $0.isLetter }), rates?[up] != nil else { return nil }
        return up
    }

    func convert(_ amount: Double, from: String, to: String) -> Double? {
        guard let r = rates, let f = r[from], let t = r[to], f != 0 else { return nil }
        return amount / f * t
    }
}

// MARK: - Window

/// Borderless window that can take key and main (AppKit defaults both to
/// false for `.borderless`). Stays at the normal window level so notes stack
/// with other apps instead of floating on top or dropping to the back.
// MARK: - Spaces

/// Which desktop Space a note sits on, so a relaunch puts it back there.
/// macOS has no public API for this; these are the private CoreGraphics
/// calls Mission Control tools use. Spaces are saved by uuid, since the
/// numeric ids get reshuffled across logins. Any failure just leaves the
/// note on the current Space.
enum Spaces {
    private typealias CID = Int32
    @_silgen_name("CGSMainConnectionID")
    private static func mainConnection() -> CID
    @_silgen_name("CGSCopySpacesForWindows")
    private static func copySpaces(_ c: CID, _ mask: Int32, _ wids: CFArray) -> Unmanaged<CFArray>?
    @_silgen_name("CGSCopyManagedDisplaySpaces")
    private static func copyDisplaySpaces(_ c: CID) -> Unmanaged<CFArray>?
    @_silgen_name("CGSMoveWindowsToManagedSpace")
    private static func moveWindows(_ c: CID, _ wids: CFArray, _ sid: Int)

    /// Every user desktop Space as (numeric id, uuid), across all displays.
    private static func all() -> [(id: Int, uuid: String)] {
        guard let displays = copyDisplaySpaces(mainConnection())?.takeRetainedValue()
                as? [[String: Any]] else { return [] }
        return displays.flatMap { ($0["Spaces"] as? [[String: Any]]) ?? [] }.compactMap {
            guard let id = $0["ManagedSpaceID"] as? Int, let uuid = $0["uuid"] as? String,
                  !uuid.isEmpty else { return nil }
            return (id, uuid)
        }
    }

    /// The uuid of the one Space the window is on, or nil when it's on none
    /// (not ordered in) or several (all-Spaces windows).
    static func uuid(of window: NSWindow) -> String? {
        guard window.windowNumber > 0,
              let ids = copySpaces(mainConnection(), 7, [window.windowNumber] as CFArray)?
                .takeRetainedValue() as? [Int], ids.count == 1 else { return nil }
        return all().first { $0.id == ids[0] }?.uuid
    }

    static func move(_ window: NSWindow, to uuid: String) {
        guard window.windowNumber > 0, let target = all().first(where: { $0.uuid == uuid }),
              uuid != Spaces.uuid(of: window) else { return }
        moveWindows(mainConnection(), [window.windowNumber] as CFArray, target.id)
    }
}

final class GlassWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

// MARK: - Block views

/// A vertical stack whose top-left is the origin, so it reads top-down as the
/// document view of a scroll view.
final class FlippedStack: NSStackView {
    override var isFlipped: Bool { true }
}

/// The grip strip at the top of each column in a conjoined note. Dragging it
/// past a small threshold tears the column out into its own window. Blocks
/// the drag from falling through to isMovableByWindowBackground so grabbing
/// the grip never moves the whole note.
private final class ColumnGrip: NSView {
    var onDragOut: ((NSEvent) -> Void)?
    private var downAt: NSPoint?

    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let w: CGFloat = 28, h: CGFloat = 4
        let pill = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2,
                          width: w, height: h)
        Style.chromeColor.withAlphaComponent(0.35).setFill()
        NSBezierPath(roundedRect: pill, xRadius: h / 2, yRadius: h / 2).fill()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

    override func mouseDown(with event: NSEvent) { downAt = event.locationInWindow }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt else { return }
        let p = event.locationInWindow
        if hypot(p.x - start.x, p.y - start.y) > 10 {
            downAt = nil
            onDragOut?(event)
        }
    }

    override func mouseUp(with event: NSEvent) { downAt = nil }
}

/// The gutter between two conjoined columns: draws the hairline down its
/// center and drags left/right to trade width between its neighbors. Blocks
/// isMovableByWindowBackground the same way the grip does, so grabbing it
/// resizes columns instead of moving the note.
private final class ColumnDivider: NSView {
    var onDrag: ((CGFloat) -> Void)?      // horizontal delta since the last event
    var onDragEnd: (() -> Void)?
    private var lastX: CGFloat?

    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        Style.separatorColor.setFill()
        NSRect(x: (bounds.width - 1) / 2, y: 0, width: 1, height: bounds.height).fill()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    override func mouseDown(with event: NSEvent) { lastX = event.locationInWindow.x }

    override func mouseDragged(with event: NSEvent) {
        guard let last = lastX else { return }
        lastX = event.locationInWindow.x
        onDrag?(event.locationInWindow.x - last)
    }

    override func mouseUp(with event: NSEvent) {
        lastX = nil
        onDragEnd?()
    }
}

/// One column of a note body: a grip strip (visible only when conjoined) over
/// a scroll view whose document is the vertical block stack — the same
/// scroll/stack setup a whole note used to own exactly one of.
private final class NoteColumn {
    let view = NSView()          // wrapper; framed by layoutColumns()
    let grip = ColumnGrip()
    let scroll = NSScrollView()
    let stack = FlippedStack()

    init() {
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            stack.topAnchor.constraint(equalTo: clip.topAnchor),
            stack.widthAnchor.constraint(equalTo: clip.widthAnchor),
        ])
        view.addSubview(grip)
        view.addSubview(scroll)
    }

    /// Place the grip (when visible) and the scroll inside the wrapper. The
    /// grip is a small target in the column's top-right corner, so the rest of
    /// the column's top edge still drags the whole window.
    func layout(gripVisible: Bool) {
        grip.isHidden = !gripVisible
        let gripH = gripVisible ? Style.gripHeight : 0
        let gripW: CGFloat = 40
        grip.frame = NSRect(x: max(view.bounds.width - gripW, 0),
                            y: view.bounds.height - Style.gripHeight,
                            width: gripW, height: Style.gripHeight)
        scroll.frame = NSRect(x: 0, y: 0, width: view.bounds.width,
                              height: view.bounds.height - gripH)
    }
}

/// Hosts the side-by-side columns below the strip. Window resizes reach it
/// through its autoresizing mask; it re-runs the manual column layout.
private final class ColumnsHost: NSView {
    var relayout: (() -> Void)?
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        relayout?()
    }
}

/// One block in a note's body. Both view types (freeform text and a fold)
/// conform, so the controller enumerates blocks without type-switching.
protocol BlockView: NSView {
    /// Serialize this block back to its saved form.
    func asBlock() -> Block
    /// The block's contribution to the switcher summary, or nil if blank.
    var summaryText: String? { get }
    /// The text view a font change / initial focus should target.
    var primaryTextView: NSTextView { get }
    /// Whether `tv` is (or belongs to) this block.
    func owns(_ tv: NSTextView) -> Bool
}

// MARK: - Images

/// Image files for inline images, one per distinct image, named by the
/// sha256 of their bytes so the same picture pasted twice is stored once.
/// Kept out of the note JSON because that file is rewritten on every save.
enum ImageStore {
    /// The object replacement character an attachment occupies in the text.
    static let placeholder = "\u{FFFC}"

    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first!
        let d = base.appendingPathComponent("Postit/images", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: d, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                               ofItemAtPath: d.path)
        return d
    }()

    static func url(for file: String) -> URL { dir.appendingPathComponent(file) }

    /// Store image bytes and return the stored file name, or nil if the data
    /// isn't an image. PNG, JPEG and GIF keep their bytes; anything else
    /// NSBitmapImageRep can read (TIFF, HEIC, BMP...) is converted to PNG.
    static func importImage(data: Data) -> String? {
        let bytes: Data, ext: String
        if let known = sniff(data) {
            bytes = data; ext = known
        } else if let rep = NSBitmapImageRep(data: data),
                  let png = rep.representation(using: .png, properties: [:]) {
            bytes = png; ext = "png"
        } else {
            return nil
        }
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let file = "\(hash).\(ext)"
        let dest = url(for: file)
        if !FileManager.default.fileExists(atPath: dest.path) {
            do { try bytes.write(to: dest, options: .atomic) } catch { return nil }
        }
        NoteStore.ownerOnly(dest)
        return file
    }

    static func importImage(url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return importImage(data: data)
    }

    /// Extension for the formats whose bytes are kept as-is, by magic number.
    private static func sniff(_ d: Data) -> String? {
        let b = [UInt8](d.prefix(8))
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if b.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if b.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "gif" }
        return nil
    }

    /// Decoded images, so layout and drawing don't hit the disk every pass.
    private static let cache = NSCache<NSString, NSImage>()

    static func image(for file: String) -> NSImage? {
        if let hit = cache.object(forKey: file as NSString) { return hit }
        guard let img = NSImage(contentsOf: url(for: file)), img.size.width > 0,
              img.size.height > 0 else { return nil }
        cache.setObject(img, forKey: file as NSString)
        return img
    }
}

/// An inline image in a note body. Carries the stored file name and display
/// width; the cell does the layout and drawing.
final class ImageAttachment: NSTextAttachment {
    let file: String
    var width: CGFloat

    init(file: String, width: CGFloat) {
        self.file = file
        self.width = width
        super.init(data: nil, ofType: nil)
        attachmentCell = ImageAttachmentCell(attachment: self)
    }

    required init?(coder: NSCoder) { fatalError("ImageAttachment is never archived") }

    /// A fresh attachment for a newly stored image: its natural width in
    /// points, so it shows at note width, or smaller if the image is smaller.
    static func fresh(file: String) -> ImageAttachment {
        ImageAttachment(file: file, width: ImageStore.image(for: file)?.size.width ?? 200)
    }
}

/// TextKit 1 cell for an ImageAttachment: sized to min(stored width, line
/// width) with the aspect ratio kept, so a note resized narrower shrinks the
/// image and widening it back grows it up to its stored width. A missing
/// file draws a grey placeholder box instead.
final class ImageAttachmentCell: NSTextAttachmentCell {
    static let missingHeight: CGFloat = 48

    init(attachment: ImageAttachment) {
        super.init(imageCell: nil)
        self.attachment = attachment
    }

    required init(coder: NSCoder) { fatalError("ImageAttachmentCell is never archived") }

    private var imageAttachment: ImageAttachment? { attachment as? ImageAttachment }
    private var storedImage: NSImage? { imageAttachment.flatMap { ImageStore.image(for: $0.file) } }

    /// Display size inside `available` points of line width.
    func displaySize(available: CGFloat) -> NSSize {
        let stored = max(imageAttachment?.width ?? 200, 1)
        let w = max(1, available > 1 ? min(stored, available) : stored).rounded(.down)
        guard let img = storedImage else { return NSSize(width: w, height: Self.missingHeight) }
        return NSSize(width: w, height: (w * img.size.height / img.size.width).rounded())
    }

    override func cellSize() -> NSSize { displaySize(available: 0) }
    override func cellBaselineOffset() -> NSPoint { .zero }
    override func wantsToTrackMouse() -> Bool { false }

    override func cellFrame(for textContainer: NSTextContainer, proposedLineFragment lineFrag: NSRect,
                            glyphPosition position: NSPoint, characterIndex charIndex: Int) -> NSRect {
        let containerW = textContainer.size.width - textContainer.lineFragmentPadding * 2
        var avail = lineFrag.width - textContainer.lineFragmentPadding * 2
        if containerW > 1 { avail = min(avail, containerW) }
        return NSRect(origin: .zero, size: displaySize(available: avail))
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        guard let img = storedImage else {
            let box = NSBezierPath(roundedRect: cellFrame.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
            NSColor(white: 0.5, alpha: 0.25).setFill()
            box.fill()
            NSColor(white: 0.7, alpha: 0.6).setStroke()
            box.stroke()
            let label = NSAttributedString(string: "missing image", attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor(white: 0.85, alpha: 0.9),
            ])
            let s = label.size()
            label.draw(at: NSPoint(x: cellFrame.midX - s.width / 2, y: cellFrame.midY - s.height / 2))
            return
        }
        img.draw(in: cellFrame, from: .zero, operation: .sourceOver, fraction: 1,
                 respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?,
                       characterIndex charIndex: Int, layoutManager: NSLayoutManager) {
        draw(withFrame: cellFrame, in: controlView)
    }
}

/// Moving inline images between a live text storage and a saved Block.
/// The saved text and RTF have the attachment characters stripped out; each
/// image is an ImageRef whose `at` is a UTF-16 offset into that stripped text.
enum ImageBody {
    /// A copy of `attr` with every attachment character removed, plus a ref
    /// for each ImageAttachment in ascending order. Attachments of any other
    /// kind (none are created today) are dropped.
    static func strip(_ attr: NSAttributedString) -> (NSAttributedString, [ImageRef]) {
        var hits: [(Int, NSTextAttachment)] = []
        let ns = attr.string as NSString
        attr.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attr.length),
                                options: []) { value, range, _ in
            guard let a = value as? NSTextAttachment else { return }
            for i in range.location..<NSMaxRange(range) where ns.character(at: i) == 0xFFFC {
                hits.append((i, a))
            }
        }
        guard !hits.isEmpty else { return (attr, []) }
        let out = NSMutableAttributedString(attributedString: attr)
        var refs: [ImageRef] = []
        for (n, (i, a)) in hits.enumerated() {
            if let img = a as? ImageAttachment {
                refs.append(ImageRef(at: i - n, file: img.file, width: img.width))
            }
        }
        for (i, _) in hits.reversed() { out.deleteCharacters(in: NSRange(location: i, length: 1)) }
        return (out, refs)
    }

    /// Put attachments back into a storage holding stripped text. Refs are
    /// applied in ascending `at` so each offset still means "in the stripped
    /// text"; out-of-range offsets clamp to the end.
    static func reinsert(_ refs: [ImageRef], into ts: NSMutableAttributedString,
                         baseAttributes: [NSAttributedString.Key: Any]) {
        var inserted = 0
        // Stable by saved order, so adjacent images (same `at`) keep theirs.
        let ordered = refs.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }
        for ref in ordered.map(\.element) {
            let loc = min(max(ref.at, 0) + inserted, ts.length)
            ts.insert(attachmentString(ImageAttachment(file: ref.file, width: ref.width),
                                       like: ts, at: loc, fallback: baseAttributes), at: loc)
            inserted += 1
        }
    }

    /// One attachment character carrying the neighbouring text's font and
    /// paragraph style, so the line it sits on keeps its look.
    static func attachmentString(_ a: NSTextAttachment, like ts: NSAttributedString, at loc: Int,
                                 fallback: [NSAttributedString.Key: Any]) -> NSAttributedString {
        var attrs = fallback
        if ts.length > 0 {
            let src = ts.attributes(at: min(max(loc - 1, 0), ts.length - 1), effectiveRange: nil)
            for key in [NSAttributedString.Key.font, .paragraphStyle, .foregroundColor] {
                if let v = src[key] { attrs[key] = v }
            }
        }
        attrs[.attachment] = a
        return NSAttributedString(string: ImageStore.placeholder, attributes: attrs)
    }
}

/// An NSTextView that sizes its own height to its content, so several can be
/// stacked in a scroll view (one per block) instead of each owning a scroller.
final class GrowingTextView: NSTextView {
    // :math mode — the evaluated result per math line, painted by draw(_:)
    // and never part of the text storage, so results can't leak into saved
    // RTF, undo, or the pasteboard.
    private var mathResults: [MathEngine.LineResult] = []

    override var intrinsicContentSize: NSSize {
        guard let lm = layoutManager, let tc = textContainer else {
            return NSSize(width: NSView.noIntrinsicMetric, height: 20)
        }
        lm.ensureLayout(for: tc)
        let h = ceil(lm.usedRect(for: tc).height) + textContainerInset.height * 2
        return NSSize(width: NSView.noIntrinsicMetric, height: max(h, 20))
    }

    override func didChangeText() {
        super.didChangeText()
        invalidateIntrinsicContentSize()
        refreshMath()
        refreshChecklistLook()
        refreshRuleLook()
        queueNormalizeRules()
    }

    // MARK: checklists (look + click)

    /// Re-derive the checklist look as layout manager *temporary* attributes:
    /// the ☐ / ☑ glyph goes clear (the layout manager paints a box over it),
    /// and a done line's body is struck through and dimmed. Temporary
    /// attributes never reach the text storage, RTF, undo, or the pasteboard,
    /// so the ink under a done line is untouched and returns when unchecked.
    func refreshChecklistLook() {
        guard let lm = layoutManager else { return }
        let ns = string as NSString
        let full = NSRange(location: 0, length: ns.length)
        if full.length > 0 {
            for key in [NSAttributedString.Key.foregroundColor, .strikethroughStyle, .strikethroughColor] {
                lm.removeTemporaryAttribute(key, forCharacterRange: full)
            }
        }
        guard Checklist.glyphs.contains(where: { string.contains($0) }) else { return }
        Checklist.enumerateLines(in: ns, touching: full) { para, done in
            lm.addTemporaryAttribute(.foregroundColor, value: NSColor.clear,
                                     forCharacterRange: NSRange(location: para.location, length: 1))
            guard done else { return }
            var body = NSRange(location: para.location + 2, length: para.length - 2)
            if body.length > 0, ns.character(at: NSMaxRange(body) - 1) == 0x0A { body.length -= 1 }
            guard body.length > 0 else { return }
            lm.addTemporaryAttributes([
                .strikethroughStyle: NSUnderlineStyle.thick.rawValue,
                .strikethroughColor: Style.doneColor,
                .foregroundColor: Style.doneColor,
            ], forCharacterRange: body)
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    // MARK: horizontal rule

    /// A paragraph that kept the rule's line metrics after the marker was
    /// deleted gets those metrics taken off. The check is read-only; the edit
    /// waits a turn so it isn't nested inside didChangeText.
    private var ruleNormalizeQueued = false

    private func queueNormalizeRules() {
        guard !ruleNormalizeQueued, ruleMetricsNeedReset() else { return }
        ruleNormalizeQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.ruleNormalizeQueued = false
            self.normalizeRules()
        }
    }

    private func ruleMetricsNeedReset() -> Bool {
        guard let ts = textStorage else { return false }
        let ns = string as NSString
        guard ns.length > 0 else { return false }
        var found = false
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length),
                               options: [.byParagraphs, .substringNotRequired]) { _, _, para, stop in
            guard para.length > 0,
                  let ps = ts.attribute(.paragraphStyle, at: para.location, effectiveRange: nil) as? NSParagraphStyle,
                  Rule.hasRuleMetrics(ps),
                  !Rule.isMarkerLine(ns.substring(with: para)) else { return }
            found = true
            stop.pointee = true
        }
        return found
    }

    private func normalizeRules() {
        guard let ts = textStorage else { return }
        let ns = string as NSString
        guard ns.length > 0 else { return }
        var fixes: [NSRange] = []
        ns.enumerateSubstrings(in: NSRange(location: 0, length: ns.length),
                               options: [.byParagraphs, .substringNotRequired]) { _, _, para, _ in
            guard para.length > 0,
                  let ps = ts.attribute(.paragraphStyle, at: para.location, effectiveRange: nil) as? NSParagraphStyle,
                  Rule.hasRuleMetrics(ps),
                  !Rule.isMarkerLine(ns.substring(with: para)) else { return }
            fixes.append(para)
        }
        guard !fixes.isEmpty else { return }
        for r in fixes.reversed() {
            guard shouldChangeText(in: r, replacementString: nil) else { continue }
            ts.removeAttribute(.paragraphStyle, range: r)
        }
        didChangeText()
    }

    func refreshRuleLook() {
        guard let lm = layoutManager else { return }
        let ns = string as NSString
        Rule.enumerate(in: ns) { para in
            var body = para
            if body.length > 0, ns.character(at: NSMaxRange(body) - 1) == 0x0A { body.length -= 1 }
            guard body.length > 0 else { return }
            lm.addTemporaryAttribute(.foregroundColor, value: NSColor.clear,
                                     forCharacterRange: body)
        }
        needsDisplay = true
    }

    /// A click on the rule's band lands on the marker, so the line selects
    /// as one thing instead of the caret falling through to the next line.
    override func characterIndexForInsertion(at point: NSPoint) -> Int {
        if let loc = ruleHit(at: point) { return loc }
        return super.characterIndexForInsertion(at: point)
    }

    private func ruleHit(at point: NSPoint) -> Int? {
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        let ns = string as NSString
        guard ns.length > 0 else { return nil }
        lm.ensureLayout(for: tc)
        let p = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        var found: Int?
        Rule.enumerate(in: ns) { para in
            let marker = NSRange(location: para.location, length: 1)
            let g = lm.glyphRange(forCharacterRange: marker, actualCharacterRange: nil)
            guard g.length > 0 else { return }
            let frag = lm.lineFragmentRect(forGlyphAt: g.location, effectiveRange: nil)
            if p.y >= frag.minY && p.y < frag.maxY { found = para.location }
        }
        return found
    }

    /// The box under `point` (view coordinates), as the range of its marker
    /// character, or nil when the press is not on a box.
    private func checklistBox(at point: NSPoint) -> NSRange? {
        guard let lm = layoutManager as? ChecklistLayoutManager else { return nil }
        let ns = string as NSString
        guard ns.length > 0 else { return nil }
        let idx = min(characterIndexForInsertion(at: point), ns.length)
        let para = ns.paragraphRange(for: NSRange(location: idx, length: 0))
        guard para.length >= 2,
              Checklist.state(of: ns.substring(with: NSRange(location: para.location, length: 2))) != nil,
              var rect = lm.boxRect(forMarkerAt: para.location) else { return nil }
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        return rect.insetBy(dx: -3, dy: -3).contains(point) ? NSRange(location: para.location, length: 1) : nil
    }

    /// Flip the marker at `range` between ☐ and ☑ as one undoable edit, keeping
    /// the selection where it was. The delegate's textDidChange saves.
    private func toggleChecklist(at range: NSRange) {
        guard let ts = textStorage else { return }
        let sel = selectedRange()
        let cur = (string as NSString).substring(with: range)
        let new = cur == String(Checklist.todo) ? String(Checklist.done) : String(Checklist.todo)
        guard shouldChangeText(in: range, replacementString: new) else { return }
        ts.replaceCharacters(in: range, with: new)     // keeps the glyph's attributes
        didChangeText()
        setSelectedRange(sel)
    }

    /// A pointing hand over every box, so it reads as clickable.
    override func resetCursorRects() {
        super.resetCursorRects()
        guard let lm = layoutManager as? ChecklistLayoutManager else { return }
        let ns = string as NSString
        guard ns.length > 0 else { return }
        Checklist.enumerateLines(in: ns, touching: NSRange(location: 0, length: ns.length)) { para, _ in
            guard var r = lm.boxRect(forMarkerAt: para.location) else { return }
            r.origin.x += textContainerOrigin.x
            r.origin.y += textContainerOrigin.y
            addCursorRect(r.insetBy(dx: -2, dy: -2), cursor: .pointingHand)
        }
    }

    /// NSTextView re-sets the I-beam on every mouse move, which beats the
    /// cursor rects above, so the hand has to be re-asserted after it. The
    /// extra tracking area makes sure moves reach this view even when the
    /// note isn't the key window.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self && $0.userInfo?["box"] != nil }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: ["box": true]))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        if checklistBox(at: convert(event.locationInWindow, from: nil)) != nil {
            NSCursor.pointingHand.set()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if checklistBox(at: convert(event.locationInWindow, from: nil)) != nil {
            NSCursor.pointingHand.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    /// Re-evaluate this block's math lines. The fast path (no ":math"
    /// anywhere) keeps normal notes at zero per-keystroke cost.
    private func refreshMath() {
        let hasMode = string.range(of: ":math", options: .caseInsensitive) != nil
        let fresh = hasMode ? MathEngine.results(for: string) : []
        if fresh != mathResults {
            mathResults = fresh
            needsDisplay = true
        }
    }

    /// Fresh currency rates landed — repaint any currency lines.
    @objc private func currencyRatesDidUpdate(_ note: Notification) { refreshMath() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawMathResults()
    }

    /// Paint each math line's "= result" after its last visual row, in the
    /// line's own font so baselines align. Pure drawing — layout, intrinsic
    /// size, and the text storage are untouched; overflow clips at the edge.
    private func drawMathResults() {
        guard !mathResults.isEmpty, let lm = layoutManager, let tc = textContainer,
              let ts = textStorage else { return }
        lm.ensureLayout(for: tc)
        let origin = textContainerOrigin
        for r in mathResults {
            guard r.lineRange.length > 0, NSMaxRange(r.lineRange) <= ts.length else { continue }
            let glyph = lm.glyphIndexForCharacter(at: NSMaxRange(r.lineRange) - 1)
            let frag = lm.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
            let font = (ts.attribute(.font, at: r.lineRange.location, effectiveRange: nil)
                        as? NSFont) ?? self.font ?? Style.noteFont(Style.defaultFont)
            let attr = NSAttributedString(string: r.display, attributes: [
                .font: font, .foregroundColor: Style.mathResultColor,
            ])
            attr.draw(at: NSPoint(x: frag.maxX + origin.x + font.pointSize * Style.mathGapFactor,
                                  y: frag.minY + origin.y))
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        // Only a width change reflows wrapping (and thus the intrinsic height);
        // vertical-only growth doesn't, so skip the extra invalidation there.
        if widthChanged { invalidateIntrinsicContentSize() }
    }

    /// Build a text view configured for auto-height inside an autolayout stack.
    static func make(delegate: NSTextViewDelegate, fontSize: CGFloat) -> GrowingTextView {
        let tv = GrowingTextView(frame: .zero)
        tv.translatesAutoresizingMaskIntoConstraints = false
        tv.isVerticallyResizable = false
        tv.isHorizontallyResizable = false
        tv.isRichText = true
        tv.allowsUndo = true
        tv.drawsBackground = false
        tv.textColor = Style.textColor
        tv.insertionPointColor = .white
        tv.textContainerInset = NSSize(width: 2, height: 4)
        // Explicit selection fill. The system highlight assumes an opaque
        // backing and leaves thin blue line artifacts on the transparent glass;
        // a plain translucent color composites cleanly instead.
        tv.selectedTextAttributes = [.backgroundColor: Style.selectionColor]
        // No system text replacement — it's what turns a double-space into a
        // period (sentence capitalization is done in the controller instead).
        tv.isAutomaticTextReplacementEnabled = false
        // Smart dashes rewrite "---" into an em dash a beat after the third
        // hyphen, so Enter never sees the rule trigger. Leave the hyphens.
        tv.isAutomaticDashSubstitutionEnabled = false
        // Touching `layoutManager` first pins the view to TextKit 1 (the rest of
        // this class already depends on it), then the checklist painter goes in.
        _ = tv.layoutManager
        tv.textContainer?.replaceLayoutManager(ChecklistLayoutManager())
        assert(tv.layoutManager is ChecklistLayoutManager)
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = true
        tv.textContainer?.heightTracksTextView = false
        tv.textContainer?.size = NSSize(width: 0, height: 10_000_000)
        tv.setContentHuggingPriority(.required, for: .vertical)
        tv.setContentCompressionResistancePriority(.required, for: .vertical)
        let f = Style.noteFont(fontSize)
        tv.font = f
        tv.typingAttributes = [.font: f, .foregroundColor: Style.textColor]
        tv.delegate = delegate
        NotificationCenter.default.addObserver(
            tv, selector: #selector(currencyRatesDidUpdate(_:)),
            name: CurrencyRates.didUpdate, object: nil)
        return tv
    }

    /// Load a block's saved content (RTF if present, else plain text), then
    /// put its inline images back at their offsets.
    func load(rtfData: Data?, plain: String, images: [ImageRef]? = nil, fontSize: CGFloat) {
        let base = Style.noteFont(fontSize)
        if let d = rtfData, let attr = NSAttributedString(rtf: d, documentAttributes: nil) {
            textStorage?.setAttributedString(attr)
            if let ts = textStorage { Style.regreenRetiredInks(ts); Style.libronize(ts) }
        } else if !plain.isEmpty {
            string = plain
            let whole = NSRange(location: 0, length: (plain as NSString).length)
            textStorage?.addAttribute(.font, value: base, range: whole)
            textStorage?.addAttribute(.foregroundColor, value: Style.textColor, range: whole)
        }
        if let refs = images, !refs.isEmpty, let ts = textStorage {
            ImageBody.reinsert(refs, into: ts,
                               baseAttributes: [.font: base, .foregroundColor: Style.textColor])
        }
        invalidateIntrinsicContentSize()
        refreshMath()
        refreshChecklistLook()
        refreshRuleLook()
    }

    /// The current content as base64 RTF (keeps per-range fonts). Inline
    /// images are not in it; use savedBody for anything that gets saved.
    var rtfBase64: String? {
        guard let ts = textStorage else { return nil }
        return ts.rtf(from: NSRange(location: 0, length: ts.length),
                      documentAttributes: [:])?.base64EncodedString()
    }

    /// What a Block saves for this body: RTF and plain text with the image
    /// attachment characters stripped, plus a ref per image (nil if none).
    var savedBody: (rtf: String?, text: String, images: [ImageRef]?) {
        guard let ts = textStorage, string.contains(ImageStore.placeholder) else {
            return (rtfBase64, string, nil)
        }
        let (stripped, refs) = ImageBody.strip(ts)
        let rtf = stripped.rtf(from: NSRange(location: 0, length: stripped.length),
                               documentAttributes: [:])?.base64EncodedString()
        return (rtf, stripped.string, refs.isEmpty ? nil : refs)
    }

    /// The body text with image characters taken out, for summaries/titles.
    /// "Image" when the body is nothing but images.
    var summaryBody: String? {
        let text = string.replacingOccurrences(of: ImageStore.placeholder, with: "")
        if Bullets.isBlank(text) {
            return text.utf16.count == string.utf16.count ? nil : "Image"
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Insert a stored image at the selection as one undoable edit.
    func insertImage(file: String) {
        let range = selectedRange()
        guard let ts = textStorage,
              shouldChangeText(in: range, replacementString: ImageStore.placeholder) else { return }
        let piece = ImageBody.attachmentString(ImageAttachment.fresh(file: file), like: ts,
                                               at: range.location, fallback: typingAttributes)
        ts.replaceCharacters(in: range, with: piece)
        setSelectedRange(NSRange(location: range.location + piece.length, length: 0))
        didChangeText()
    }

    /// Raw image data on the pasteboard (a screenshot, "Copy Image"), when
    /// the pasteboard isn't really text or a file. Stage 2 widens this.
    private func pastedImageData(_ pb: NSPasteboard) -> Data? {
        let types = pb.types ?? []
        guard !types.contains(.fileURL), !types.contains(.rtf) else { return nil }
        return pb.data(forType: .png) ?? pb.data(forType: .tiff)
    }

    /// Paste as plain text restyled to the note's look — so text copied from a
    /// browser or another app doesn't drag in black text or a foreign font.
    /// Keeps the size/font at the cursor and the current typing ink (the
    /// default white unless a swatch is active).
    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general
        let font = (typingAttributes[.font] as? NSFont) ?? Style.noteFont(Style.defaultFont)
        let color = (typingAttributes[.foregroundColor] as? NSColor) ?? Style.textColor

        if let data = pastedImageData(pb), let file = ImageStore.importImage(data: data) {
            insertImage(file: file)
            return
        }

        // Rich paste: copy red (or any ink) text from one note into another and
        // it stays that color. Keep every run's foreground color when it's one
        // of our ink swatches; anything else — foreign colors from a browser or
        // another app — collapses to the ink at the cursor. The font/size is
        // always forced to the note's own so nothing drags in a stray typeface.
        if let data = pb.data(forType: .rtf),
           let rich = NSAttributedString(rtf: data, documentAttributes: nil), rich.length > 0 {
            let styled = NSMutableAttributedString(attributedString: rich)
            let whole = NSRange(location: 0, length: styled.length)
            styled.enumerateAttribute(.foregroundColor, in: whole, options: []) { value, range, _ in
                styled.addAttribute(.foregroundColor,
                                    value: Style.matchedInk(value as? NSColor) ?? color,
                                    range: range)
            }
            styled.addAttribute(.font, value: font, range: whole)
            let range = selectedRange()
            if shouldChangeText(in: range, replacementString: styled.string) {
                textStorage?.replaceCharacters(in: range, with: styled)
                setSelectedRange(NSRange(location: range.location + styled.length, length: 0))
                didChangeText()
            }
            return
        }

        guard let plain = pb.string(forType: .string) else {
            super.paste(sender)
            return
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let styled = NSAttributedString(string: plain, attributes: attrs)
        let range = selectedRange()
        if shouldChangeText(in: range, replacementString: plain) {
            textStorage?.replaceCharacters(in: range, with: styled)
            setSelectedRange(NSRange(location: range.location + styled.length, length: 0))
            didChangeText()
        }
    }

    // MARK: dragging a selection out

    // AppKit only counts a dragged selection as a *move* when it lands back in
    // the very text view it came from; a drop anywhere else copies. A note is
    // built from one text view per block, so that made every drag between two
    // blocks — or two notes — leave the original sitting where it was. The
    // range a drag lifted is remembered here, and whichever block accepts the
    // drop asks the source to take it out. A drop into another app still
    // copies: losing a note's text because it was dragged into a browser field
    // would be a nasty surprise.
    private var draggedRange = NSRange(location: 0, length: 0)
    private var draggedText = ""

    /// A press inside the selection is what starts a text drag, and AppKit runs
    /// the whole drag inside its own mouseDown — so the range is noted on the
    /// way in, before the selection can move.
    override func mouseDown(with event: NSEvent) {
        // A press on a checkbox toggles it and stops there, so the caret
        // stays where it was.
        if let box = checklistBox(at: convert(event.locationInWindow, from: nil)) {
            toggleChecklist(at: box)
            return
        }
        rememberSelectionForDrag()
        super.mouseDown(with: event)
    }

    /// Filling a pasteboard from the selection also happens at the top of a
    /// drag. It's the copy path too, which is harmless: the range only ever
    /// gets used by a drop that names this view as its source.
    override func writeSelection(to pboard: NSPasteboard,
                                 types: [NSPasteboard.PasteboardType]) -> Bool {
        rememberSelectionForDrag()
        return super.writeSelection(to: pboard, types: types)
    }

    private func rememberSelectionForDrag() {
        let range = selectedRange()
        guard range.length > 0, NSMaxRange(range) <= (string as NSString).length else { return }
        draggedRange = range
        draggedText = (string as NSString).substring(with: range)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let source = sender.draggingSource as? GrowingTextView
        let ok = super.performDragOperation(sender)
        if ok, let source, source !== self { source.removeDraggedSelection() }
        return ok
    }

    /// Lift the text a drag carried away out of this block. Called by the block
    /// that accepted the drop. A no-op if the text there has changed since the
    /// drag started — then AppKit already handled the move itself.
    func removeDraggedSelection() {
        let range = draggedRange
        draggedRange = NSRange(location: 0, length: 0)
        guard range.length > 0, let ts = textStorage, NSMaxRange(range) <= ts.length,
              (string as NSString).substring(with: range) == draggedText,
              shouldChangeText(in: range, replacementString: "") else { return }
        ts.deleteCharacters(in: range)
        setSelectedRange(NSRange(location: range.location, length: 0))
        didChangeText()
    }
}

extension GrowingTextView: BlockView {
    func asBlock() -> Block {
        let body = savedBody
        return Block(kind: .text, rtf: body.rtf, text: body.text, images: body.images)
    }
    var summaryText: String? { summaryBody }
    var primaryTextView: NSTextView { self }
    func owns(_ tv: NSTextView) -> Bool { tv === self }
}

/// The window's field editor for section titles. Everything about it is the
/// stock editor except one gesture: press inside an existing selection and
/// drag, and instead of dragging the text out you're dragging the whole
/// section — header, body and all — to another spot in the note. Pressing
/// outside the selection (or clicking without moving) behaves normally.
final class TitleFieldEditor: NSTextView {
    /// Fired when a press inside the selection turns into a drag. The
    /// controller resolves the field to its section and runs the move.
    var onDragOut: ((NSTextField) -> Void)?

    override func mouseDown(with event: NSEvent) {
        let sel = selectedRange()
        guard event.clickCount == 1, sel.length > 0,
              let field = delegate as? NSTextField, onDragOut != nil,
              hitsSelection(event) else {
            super.mouseDown(with: event)
            return
        }
        // Peek at the rest of the gesture before committing to either reading:
        // travel past the threshold means a drag, a plain mouse-up means the
        // click should just drop the caret where it landed (what the stock
        // editor does for a click inside a selection).
        let start = event.locationInWindow
        while let e = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp],
                                      until: .distantFuture,
                                      inMode: .eventTracking, dequeue: true) {
            if e.type == .leftMouseUp {
                let p = convert(e.locationInWindow, from: nil)
                setSelectedRange(NSRange(location: characterIndexForInsertion(at: p), length: 0))
                return
            }
            let p = e.locationInWindow
            if hypot(p.x - start.x, p.y - start.y) > Style.dragThreshold {
                // Hand off on the next turn of the loop: the drag ends this
                // field's editing session, and tearing the editor out of the
                // view tree inside its own mouseDown is asking for trouble.
                let handoff = onDragOut
                DispatchQueue.main.async { handoff?(field) }
                return
            }
        }
    }

    /// Dropping body text into a fold's title moves it too, same as a drop
    /// into another block.
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let source = sender.draggingSource as? GrowingTextView
        let ok = super.performDragOperation(sender)
        if ok, let source { source.removeDraggedSelection() }
        return ok
    }

    /// Whether the press landed on the selected glyphs themselves (a title is
    /// one line, so the selection is a single rectangle).
    private func hitsSelection(_ event: NSEvent) -> Bool {
        guard let lm = layoutManager, let tc = textContainer else { return false }
        let glyphs = lm.glyphRange(forCharacterRange: selectedRange(), actualCharacterRange: nil)
        let rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)
            .offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
        return rect.insetBy(dx: -1, dy: -2).contains(convert(event.locationInWindow, from: nil))
    }
}

/// A header row that knows when the pointer is over it, so the ✕ can show
/// only on hover.
private final class HoverStack: NSStackView {
    var onHover: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: .zero,
                               options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

/// A collapsible section: a disclosure header with an editable title and a
/// delete button, over a foldable rich-text body. Like an Obsidian fold.
final class SectionView: NSView, NSTextFieldDelegate {
    let body: GrowingTextView
    private var disclosure: NSButton!
    private var deleteButton: NSButton!
    private let titleField = NSTextField()
    private var collapsed: Bool
    private var titleInkName: String?
    private let onChange: () -> Void
    private let onDelete: (SectionView) -> Void
    private let onTitleFontStep: (SectionView, CGFloat) -> Void
    private let onTitleShortcut: (SectionView, Character) -> Void
    private let onTitleReturn: (SectionView) -> Void

    var title: String { titleField.stringValue }
    var isCollapsed: Bool { collapsed }
    var titleInk: String? { titleInkName }

    /// Fired when a press on a collapsed fold turns into a drag: closed up, the
    /// whole fold is one tile you can pick up anywhere. The controller runs the
    /// move. An open fold is dragged by its title instead, since its body is
    /// live text that still needs to take clicks.
    var onDragOut: ((SectionView) -> Void)?

    // Title state before the in-flight keystroke (prev) and now (cur), fed by
    // field-editor selection notifications — which fire before the control's
    // text-change hook — so a double-tap shortcut can restore a selection the
    // first trigger character replaced, same contract as the body blocks.
    private var titlePrev: (text: String, sel: NSRange) = ("", NSRange())
    private var titleCur:  (text: String, sel: NSRange) = ("", NSRange())
    private var pendingTitleShortcut: (char: Character, location: Int, replaced: String)?
    // Guards the re-entrant text change our own auto-capitalize edit provokes.
    private var applyingTitleCase = false

    init(block: Block, fontSize: CGFloat, textDelegate: NSTextViewDelegate,
         onChange: @escaping () -> Void,
         onDelete: @escaping (SectionView) -> Void,
         onTitleFontStep: @escaping (SectionView, CGFloat) -> Void,
         onTitleShortcut: @escaping (SectionView, Character) -> Void,
         onTitleReturn: @escaping (SectionView) -> Void) {
        self.body = GrowingTextView.make(delegate: textDelegate, fontSize: fontSize)
        self.collapsed = block.collapsed
        self.onChange = onChange
        self.onDelete = onDelete
        self.onTitleFontStep = onTitleFontStep
        self.onTitleShortcut = onTitleShortcut
        self.onTitleReturn = onTitleReturn
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build(block: block, fontSize: fontSize)
        NotificationCenter.default.addObserver(
            self, selector: #selector(titleSelectionChanged(_:)),
            name: NSTextView.didChangeSelectionNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError("no coder") }

    deinit { NotificationCenter.default.removeObserver(self) }

    /// Every selection change in this title's field editor: roll the snapshot
    /// pair forward, and keep the editor's selection fill translucent so ink
    /// changes show live under the highlight instead of after deselecting.
    @objc private func titleSelectionChanged(_ note: Notification) {
        guard let ed = note.object as? NSTextView, ed.isFieldEditor,
              (ed.delegate as? NSTextField) === titleField else { return }
        ed.selectedTextAttributes = [.backgroundColor: Style.selectionColor]
        // The window shares one field editor across every title, and it keeps
        // the last caret color it was given — repaint it to this title's ink
        // every time so hopping between colored headers updates the cursor.
        ed.insertionPointColor = Style.inkColor(named: titleInkName)
        titlePrev = titleCur
        titleCur = (ed.string, ed.selectedRange())
    }

    private func build(block: Block, fontSize: CGFloat) {
        disclosure = chromeSymbolButton("chevron.down", point: 9, target: self, action: #selector(toggle))
        disclosure.setContentHuggingPriority(.required, for: .horizontal)
        // A comfortably larger hitbox than the 9pt glyph itself — the fold
        // toggle gets hit constantly and shouldn't demand pixel aim.
        NSLayoutConstraint.activate([
            disclosure.widthAnchor.constraint(equalToConstant: 24),
            disclosure.heightAnchor.constraint(equalToConstant: 22),
        ])
        updateDisclosureImage()

        titleField.stringValue = block.title
        titleField.placeholderString = "Dropdown menu"
        titleField.isBordered = false
        titleField.drawsBackground = false
        titleField.textColor = Style.textColor
        titleField.font = NSFont.systemFont(ofSize: block.titleSize ?? max(fontSize, 13),
                                            weight: .semibold)
        titleField.focusRingType = .none
        titleField.lineBreakMode = .byTruncatingTail
        titleField.delegate = self
        // The field spans the row (low hugging) so it can never be squeezed
        // out of view; the ✕ sits at the far edge.
        titleField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        setTitleInk(name: block.titleInk)

        // Invisible until the pointer is over the row (see HoverStack below).
        let del = chromeSymbolButton("xmark", point: 9, target: self, action: #selector(deleteTapped))
        del.toolTip = "Delete section"
        del.setContentHuggingPriority(.required, for: .horizontal)
        del.alphaValue = 0
        deleteButton = del

        let header = HoverStack(views: [disclosure, titleField, del])
        header.orientation = .horizontal
        header.spacing = 6
        header.alignment = .centerY
        header.translatesAutoresizingMaskIntoConstraints = false
        header.onHover = { [weak del] inside in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                del?.animator().alphaValue = inside ? 1 : 0
            }
        }

        body.load(rtfData: block.rtfData, plain: block.text, images: block.images, fontSize: fontSize)
        body.textContainerInset = NSSize(width: 16, height: 4)   // indent under the header

        let vstack = FlippedStack(views: [header, body])
        vstack.orientation = .vertical
        vstack.spacing = 3
        vstack.alignment = .leading
        vstack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(vstack)
        NSLayoutConstraint.activate([
            vstack.leadingAnchor.constraint(equalTo: leadingAnchor),
            vstack.trailingAnchor.constraint(equalTo: trailingAnchor),
            vstack.topAnchor.constraint(equalTo: topAnchor),
            vstack.bottomAnchor.constraint(equalTo: bottomAnchor),
            header.widthAnchor.constraint(equalTo: vstack.widthAnchor),
            body.widthAnchor.constraint(equalTo: vstack.widthAnchor),
        ])
        body.isHidden = collapsed
    }

    @objc private func toggle() {
        collapsed.toggle()
        body.isHidden = collapsed
        updateDisclosureImage()
        onChange()
    }

    @objc private func deleteTapped() { onDelete(self) }

    private func updateDisclosureImage() {
        disclosure.image = symbolImage(collapsed ? "chevron.right" : "chevron.down", point: 9)
    }

    func controlTextDidChange(_ obj: Notification) {
        if applyingTitleCase { return }   // skip the echo of our own case edit
        detectTitleShortcut()
        autoCapitalizeTitle()
        onChange()
    }

    /// Auto-capitalize sentence starts in the header, the same as the body
    /// blocks: once a word is finished (space or punctuation typed after it)
    /// its first letter comes out uppercase if it begins a sentence; a lone
    /// "i" becomes "I". Runs after the shortcut check so an uppercase ink
    /// trigger (RR/GG/BB/WW) is never disturbed. The title edits through the
    /// window's shared field editor, which doesn't route the NSTextView change
    /// hook the body uses, so this lives here and diffs against the snapshot.
    private func autoCapitalizeTitle() {
        guard let ed = titleField.currentEditor() as? NSTextView,
              !ed.hasMarkedText() else { return }
        let text = ed.string as NSString
        let sel = ed.selectedRange()
        // Only a single, just-typed character right before the caret qualifies
        // (same snapshot diff the shortcut detector uses), so pastes and edits
        // elsewhere in the title are left alone.
        let pre = titlePrev
        guard sel.length == 0, sel.location >= 2,
              sel.location == pre.sel.location + 1,
              text.length == (pre.text as NSString).length - pre.sel.length + 1,
              let typed = text.substring(with: NSRange(location: sel.location - 1, length: 1)).first,
              sentenceTerminators.contains(typed) else { return }
        capitalizeTitleWord(endingAt: sel.location - 1, in: ed)
    }

    /// Uppercase the first letter of the word ending at `location` when it
    /// starts a sentence (or is "i"). Also used when Return leaves the title.
    private func capitalizeTitleWord(endingAt location: Int, in ed: NSTextView) {
        let text = ed.string as NSString
        guard location > 0, location <= text.length else { return }
        var start = location
        while start > 0, let sc = Unicode.Scalar(text.character(at: start - 1)),
              Character(sc).isLetter || Character(sc).isNumber || sc == "'" {
            start -= 1
        }
        guard start < location else { return }
        let word = text.substring(with: NSRange(location: start, length: location - start))
        guard let ch = word.first, ch.isLowercase,
              word == "i" || titleStartsSentence(at: start, in: text) else { return }
        let sel = ed.selectedRange()
        applyingTitleCase = true
        ed.insertText(String(ch).uppercased(), replacementRange: NSRange(location: start, length: 1))
        ed.setSelectedRange(sel)
        applyingTitleCase = false
    }

    /// Whether a character at `location` in the title begins a sentence: the
    /// start of the field, or after . ! ? followed by whitespace. Mirrors the
    /// body's rule (a title is single-line, so there are no newlines to walk).
    private func titleStartsSentence(at location: Int, in s: NSString) -> Bool {
        var i = location - 1
        var sawSpace = false
        while i >= 0 {
            guard let scalar = Unicode.Scalar(s.character(at: i)) else { return false }
            let char = Character(scalar)
            if char == " " || char == "\t" { sawSpace = true; i -= 1; continue }
            return sawSpace && ".!?".contains(char)
        }
        return true                             // nothing before it — title start
    }

    /// Double-tap shortcuts inside the header — same triggers and the same
    /// selection contract as the body (RR/GG/BB/WW ink, ## new section). The
    /// title edits through the window's field editor, which never routes the
    /// NSTextView delegate hooks the body blocks use, so this diffs the title
    /// against its pre-keystroke snapshot after each change: the first tap
    /// arms (remembering any selection it replaced), the second removes both
    /// trigger characters, restores and re-selects the replaced text, and
    /// fires the action — select a word, type GG, and the word survives with
    /// the title turning green, instead of vanishing under the first G.
    private func detectTitleShortcut() {
        guard let ed = titleField.currentEditor() as? NSTextView else { return }
        let text = ed.string as NSString
        let sel = ed.selectedRange()
        guard sel.length == 0, sel.location >= 1,
              let ch = text.substring(with: NSRange(location: sel.location - 1, length: 1)).first,
              Style.shortcutTriggers.contains(ch) else {
            pendingTitleShortcut = nil
            return
        }
        // Second tap of an armed pair, typed right behind the first.
        if let p = pendingTitleShortcut, p.char == ch, sel.location == p.location + 2 {
            pendingTitleShortcut = nil
            ed.insertText(p.replaced, replacementRange: NSRange(location: p.location, length: 2))
            ed.setSelectedRange(NSRange(location: p.location,
                                        length: (p.replaced as NSString).length))
            onTitleShortcut(self, ch)
            return
        }
        // First tap: arm only if this change was a single typed character
        // (per the snapshot diff), remembering the selection it replaced.
        let pre = titlePrev
        guard sel.location == pre.sel.location + 1,
              text.length == (pre.text as NSString).length - pre.sel.length + 1 else {
            pendingTitleShortcut = nil
            return
        }
        let replaced = pre.sel.length > 0 ? (pre.text as NSString).substring(with: pre.sel) : ""
        pendingTitleShortcut = (ch, sel.location - 1, replaced)
    }

    /// Shift+Up / Shift+Down inside the header: forward to the controller's
    /// font stepper instead of AppKit's line-wise selection extension.
    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.moveUpAndModifySelection(_:)):
            onTitleFontStep(self, +1)
            return true
        case #selector(NSResponder.moveDownAndModifySelection(_:)):
            onTitleFontStep(self, -1)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            // Return at the end of the title hops out of the header onto a
            // normal line just below the section — the way to put breathing
            // room between folds. Mid-title Return keeps the default commit.
            let sel = textView.selectedRange()
            if sel.length == 0, sel.location == (textView.string as NSString).length {
                capitalizeTitleWord(endingAt: sel.location, in: textView)
                onTitleReturn(self)
                return true
            }
            return false
        default:
            return false
        }
    }

    /// Font size of the section header right now.
    var titleFontSize: CGFloat { titleField.font?.pointSize ?? 13 }

    /// Resize the header font, keeping the live field editor in sync so the
    /// glyphs and the insertion point update while you're typing in it.
    func setTitleFontSize(_ size: CGFloat) {
        let f = NSFont.systemFont(ofSize: size, weight: .semibold)
        titleField.font = f
        titleField.invalidateIntrinsicContentSize()
        syncFieldEditor(.font, f)
    }

    /// Color the whole header with a named ink swatch (nil = default white),
    /// keeping the live field editor in sync the same way.
    func setTitleInk(name: String?) {
        titleInkName = name
        let color = Style.inkColor(named: name)
        titleField.textColor = color
        syncFieldEditor(.foregroundColor, color)
        (titleField.currentEditor() as? NSTextView)?.insertionPointColor = color
    }

    /// Apply an attribute across the live field editor (when the title is
    /// mid-edit) so existing glyphs and the typing attributes both pick it up.
    private func syncFieldEditor(_ key: NSAttributedString.Key, _ value: Any) {
        guard let ed = titleField.currentEditor() as? NSTextView else { return }
        ed.textStorage?.addAttribute(
            key, value: value,
            range: NSRange(location: 0, length: (ed.string as NSString).length))
        ed.typingAttributes[key] = value
    }

    /// Whether `field` is this section's header (for field-editor routing).
    // MARK: dragging a collapsed fold

    /// While it's collapsed the fold is one draggable tile, so presses land on
    /// the section itself rather than falling through to the title field. The
    /// chevron and the delete button keep their own hit areas.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        guard collapsed, onDragOut != nil, hit != nil,
              hit !== disclosure, hit !== deleteButton else { return hit }
        return self
    }

    /// A press on a collapsed fold. Travel past the drag threshold and the
    /// whole fold comes with the cursor; let go without moving and the click
    /// goes where it would have anyway — the caret into the title.
    override func mouseDown(with event: NSEvent) {
        guard collapsed, onDragOut != nil else {
            super.mouseDown(with: event)
            return
        }
        if event.clickCount > 1 {               // double-click still edits the title
            placeCaretInTitle(at: event.locationInWindow)
            titleField.currentEditor()?.selectWord(nil)
            return
        }
        let start = event.locationInWindow
        while let e = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp],
                                      until: .distantFuture,
                                      inMode: .eventTracking, dequeue: true) {
            if e.type == .leftMouseUp {
                placeCaretInTitle(at: e.locationInWindow)
                return
            }
            let p = e.locationInWindow
            if hypot(p.x - start.x, p.y - start.y) > Style.dragThreshold {
                // Hand off on the next turn of the loop, for the same reason the
                // title editor does: the move rearranges the view tree, and
                // doing that inside our own mouseDown is asking for trouble.
                let handoff = onDragOut
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    handoff?(self)
                }
                return
            }
        }
    }

    /// Put the caret in the title where the click landed — a collapsed fold
    /// swallows its own clicks so it can be dragged, so it passes them on.
    private func placeCaretInTitle(at windowPoint: NSPoint) {
        window?.makeFirstResponder(titleField)
        guard let ed = titleField.currentEditor() as? NSTextView else { return }
        let p = ed.convert(windowPoint, from: nil)
        ed.setSelectedRange(NSRange(location: ed.characterIndexForInsertion(at: p), length: 0))
    }

    func ownsTitleField(_ field: NSTextField) -> Bool { field === titleField }

    /// Move keyboard focus into the title field (after inserting a new section).
    func focusTitle() { window?.makeFirstResponder(titleField) }

    /// Drop pre-existing rich text into the fold's body — used when a selection
    /// is lifted out of a text block and wrapped in a brand-new section.
    func setBody(_ attr: NSAttributedString) {
        body.textStorage?.setAttributedString(attr)
        body.invalidateIntrinsicContentSize()
    }

    /// Serialize back to a Block for saving.
    func asBlock() -> Block {
        let saved = body.savedBody
        return Block(kind: .section, rtf: saved.rtf, text: saved.text,
                     title: titleField.stringValue, collapsed: collapsed,
                     titleSize: titleFontSize, titleInk: titleInkName, images: saved.images)
    }
}

extension SectionView: BlockView {
    var summaryText: String? {
        let t = title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        return body.summaryBody
    }
    var primaryTextView: NSTextView { body }
    func owns(_ tv: NSTextView) -> Bool { tv === body }
}

/// Which vertical edge of a note another note is hovering over / docking to.

// MARK: - Note drawer

/// The drawer's handle: a 112×4 pill (ColumnGrip's, stretched), turned vertical,
/// brightening on hover. Sits in the note's left padding while the drawer is
/// closed and rides the drawer's right edge while it's open. Eats its own
/// mouse-down so the click never turns into a window drag.
private final class DrawerTab: NSView {
    var onTap: (() -> Void)?
    var onDrag: ((CGFloat) -> Void)?           // horizontal delta in window points
    var onDragEnd: (() -> Void)?
    var drawsBar = true
    private var hot = false { didSet { needsDisplay = true } }
    private var downAt: NSPoint?
    private var lastX: CGFloat = 0
    private var dragging = false

    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { hot = true }
    override func mouseExited(with event: NSEvent)  { hot = false }
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: drawsBar ? .pointingHand : .resizeLeftRight)
    }
    override func mouseDown(with event: NSEvent) {
        downAt = event.locationInWindow
        lastX = downAt!.x
        dragging = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt, onDrag != nil else { return }
        let p = event.locationInWindow
        if !dragging, abs(p.x - start.x) > Style.dragThreshold { dragging = true }
        guard dragging else { return }
        onDrag?(p.x - lastX)
        lastX = p.x
    }
    override func mouseUp(with event: NSEvent) {
        let was = dragging
        downAt = nil
        dragging = false
        if was { onDragEnd?(); return }
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onTap?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard drawsBar else { return }
        let w: CGFloat = 4, h: CGFloat = 112
        let bar = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
        Style.chromeColor.withAlphaComponent(hot ? Style.drawerTabHot : Style.drawerTabIdle).setFill()
        NSBezierPath(roundedRect: bar, xRadius: w / 2, yRadius: w / 2).fill()
    }
}

/// One note in the drawer list: the note's first line, a hover tint, and the
/// selection blue when it's the note this drawer belongs to. Click opens the
/// note; drag past a few points and the row moves within the list instead.
private final class DrawerRow: NSView {
    let noteID: String
    var isCurrent = false { didSet { card.isCurrent = isCurrent } }
    var onOpen: (() -> Void)?
    var onDelete: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: ((NSPoint) -> Void)?       // window coordinates
    var onDragEnded: ((Bool) -> Void)?          // true if a drag actually happened
    var onSwipeOpened: (() -> Void)?           // so sibling rows can tuck back in
    private let card = RowCard()
    private let label = PassThroughLabel(labelWithString: "")
    private let trash = NSButton()
    private var hovered = false { didSet { card.hovered = hovered } }
    private var downAt: NSPoint?
    private var dragging = false
    // Swipe state: how far the card is slid left, and which axis the current
    // two-finger gesture locked to (so vertical scrolls still reach the list).
    private var swipe: CGFloat = 0
    private enum Axis { case undecided, horizontal, vertical }
    private var axis: Axis = .undecided

    init(id: String, title: String) {
        noteID = id
        super.init(frame: NSRect(x: 0, y: 0, width: Style.drawerWidth, height: Style.drawerRowH))

        // Trash sits under the card's right end and shows as the card slides.
        trash.title = ""
        trash.isBordered = false
        trash.setButtonType(.momentaryChange)
        trash.refusesFirstResponder = true
        trash.wantsLayer = true
        trash.layer?.backgroundColor = Style.drawerDeleteRed.cgColor
        trash.layer?.cornerRadius = 9
        trash.image = symbolImage("trash", point: 12)
        trash.imagePosition = .imageOnly
        trash.contentTintColor = .white
        trash.toolTip = "Delete note"
        trash.target = self
        trash.action = #selector(deleteFromMenu)
        trash.isHidden = true
        trash.autoresizingMask = [.minXMargin]
        addSubview(trash)

        card.frame = bounds
        card.autoresizingMask = [.width, .height]
        addSubview(card)

        label.stringValue = title.isEmpty ? "Untitled" : title
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .medium)
        label.textColor = title.isEmpty ? Style.chromeColor : Style.textColor
        label.lineBreakMode = .byTruncatingTail
        label.frame = NSRect(x: 12, y: (Style.drawerRowH - 17) / 2, width: Style.drawerWidth - 28, height: 17)
        label.autoresizingMask = [.width]
        card.addSubview(label)
        layoutSwipe()
    }

    override func layout() {
        super.layout()
        layoutSwipe()
    }

    /// Card slid left by `swipe`; trash pinned at the right, only as wide as
    /// what's been revealed so it never pokes out past the card.
    private func layoutSwipe() {
        card.frame = NSRect(x: -swipe, y: 0, width: bounds.width, height: bounds.height)
        let w = min(Style.drawerSwipeW, max(swipe, 0)) - 6
        trash.frame = NSRect(x: bounds.width - 8 - max(w, 0), y: 1, width: max(w, 0), height: bounds.height - 2)
        trash.isHidden = swipe <= 0
    }

    /// Snap the card open (trash showing) or closed.
    func setSwipe(open: Bool, animated: Bool = true) {
        let target: CGFloat = open ? Style.drawerSwipeW : 0
        guard target != swipe else { return }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                ctx.allowsImplicitAnimation = true
                swipe = target
                layoutSwipe()
                card.animator().frame = NSRect(x: -swipe, y: 0, width: bounds.width, height: bounds.height)
            }
        } else {
            swipe = target
            layoutSwipe()
        }
    }

    /// Two-finger swipes. The first meaningful delta picks an axis for the
    /// whole gesture: sideways slides the card, up/down goes to the scroll
    /// view like any other scroll. Momentum after a sideways swipe is dropped.
    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began { axis = .undecided }
        if axis == .undecided {
            let dx = abs(event.scrollingDeltaX), dy = abs(event.scrollingDeltaY)
            if dx > dy, dx > 0.5 { axis = .horizontal }
            else if dy > 0 { axis = .vertical }
        }
        guard axis == .horizontal else { super.scrollWheel(with: event); return }
        if event.momentumPhase != [] { return }
        // Fingers moving left should slide the card left regardless of the
        // user's scroll-direction setting.
        let fingers = event.isDirectionInvertedFromDevice ? event.scrollingDeltaX : -event.scrollingDeltaX
        let opened = swipe > 0
        swipe = max(0, min(Style.drawerSwipeW * 1.15, swipe - fingers))
        layoutSwipe()
        if !opened, swipe > 0 { onSwipeOpened?() }
        if event.phase == .ended || event.phase == .cancelled {
            setSwipe(open: swipe > Style.drawerSwipeW * 0.45)
            axis = .undecided
        }
    }
    required init?(coder: NSCoder) { fatalError("unused") }

    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds,
                                       options: [.mouseEnteredAndExited, .activeAlways],
                                       owner: self, userInfo: nil))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent)  { hovered = false }

    /// The card face, drawn by RowCard (a plain click-through subview so the
    /// row keeps every mouse event and the card can slide for swipe-to-delete).
    private final class RowCard: NSView {
        var isCurrent = false { didSet { needsDisplay = true } }
        var hovered = false { didSet { needsDisplay = true } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            // The card reads as a tab off the drawer's left edge: square and
            // flush on the left, rounded only on the right. The rect starts
            // past x=0 so the left stroke clips away and the fill runs clean
            // to the edge.
            let r = NSRect(x: -2, y: 0.5, width: bounds.width - 8 + 2, height: bounds.height - 1)
            let path = NSBezierPath()
            let rad: CGFloat = 9
            path.move(to: NSPoint(x: r.minX, y: r.minY))
            path.line(to: NSPoint(x: r.maxX - rad, y: r.minY))
            path.appendArc(withCenter: NSPoint(x: r.maxX - rad, y: r.minY + rad),
                           radius: rad, startAngle: -90, endAngle: 0)
            path.line(to: NSPoint(x: r.maxX, y: r.maxY - rad))
            path.appendArc(withCenter: NSPoint(x: r.maxX - rad, y: r.maxY - rad),
                           radius: rad, startAngle: 0, endAngle: 90)
            path.line(to: NSPoint(x: r.minX, y: r.maxY))
            path.close()
            (isCurrent ? Style.selectionColor : hovered ? Style.drawerHover : Style.drawerCard).setFill()
            path.fill()
            Style.drawerCardEdge.setStroke()
            path.lineWidth = 1
            path.stroke()
        }
    }
    private final class PassThroughLabel: NSTextField {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open", action: #selector(openFromMenu), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Delete Note…", action: #selector(deleteFromMenu), keyEquivalent: "").target = self
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc private func openFromMenu() { onOpen?() }
    @objc private func deleteFromMenu() { onDelete?() }

    override func mouseDown(with event: NSEvent) {
        if swipe > 0 { setSwipe(open: false); downAt = nil; return }
        downAt = event.locationInWindow
        dragging = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt else { return }
        let p = event.locationInWindow
        if !dragging, hypot(p.x - start.x, p.y - start.y) > Style.dragThreshold {
            dragging = true
            alphaValue = Style.dragSourceAlpha
            onDragBegan?()
        }
        if dragging { onDragMoved?(p) }
    }
    override func mouseUp(with event: NSEvent) {
        let wasDrag = dragging
        downAt = nil
        dragging = false
        alphaValue = 1
        onDragEnded?(wasDrag)
        if !wasDrag, bounds.contains(convert(event.locationInWindow, from: nil)) { onOpen?() }
    }
}

/// The slide-in note-card: flat on the left where it joins the note's edge,
/// rounded on the right, its own glass edge and shadow. Holds a "NOTES" header
/// with a "+" for a new note, and a scrolling list of DrawerRows. Reordering
/// happens here: a dragged row's landing slot is shown with a thin blue line.
private final class NoteDrawer: NSView {
    var onOpen: ((String) -> Void)?
    var onDelete: ((String, String) -> Void)?
    var onNew: (() -> Void)?
    var onReorder: (([String]) -> Void)?
    var onResize: ((CGFloat) -> Void)?         // horizontal delta
    var onResizeEnd: (() -> Void)?
    private let clip = NSView()
    private let scroll = NSScrollView()
    private let stack = FlippedStack()
    private var rows: [DrawerRow] = []
    private weak var marker: NSView?
    private var dropIndex: Int?

    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        // Outer view carries the shadow; `clip` rounds only the right corners
        // (the left edge is glued to the note). The glass inside is widened
        // past the left edge so its own rounded left corners get clipped off.
        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -4)
        layer?.masksToBounds = false

        clip.frame = bounds
        clip.autoresizingMask = [.width, .height]
        clip.wantsLayer = true
        clip.layer?.cornerRadius = Style.drawerRadius
        clip.layer?.cornerCurve = .continuous
        clip.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        clip.layer?.masksToBounds = true
        addSubview(clip)

        let r = Style.drawerRadius
        let glassRect = NSRect(x: -r, y: 0, width: bounds.width + r, height: bounds.height)
        let backing: NSView
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView(frame: glassRect)
            g.cornerRadius = r
            g.tintColor = Style.drawerTint
            g.style = .clear
            backing = g
        } else {
            let v = NSVisualEffectView(frame: glassRect)
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            let tint = NSView(frame: v.bounds)
            tint.autoresizingMask = [.width, .height]
            tint.wantsLayer = true
            tint.layer?.backgroundColor = Style.drawerTint.cgColor
            v.addSubview(tint)
            backing = v
        }
        backing.autoresizingMask = [.width, .height]
        clip.addSubview(backing)
        // Temporary: drawer grain is off for the same clear-glass look.

        let header = NSTextField(labelWithString: "NOTES")
        header.font = NSFont.systemFont(ofSize: 10, weight: .semibold)
        header.textColor = Style.chromeColor
        header.frame = NSRect(x: 14, y: frame.height - 24, width: 60, height: 14)
        header.autoresizingMask = [.minYMargin]
        clip.addSubview(header)

        let plus = chromeSymbolButton("plus", point: 10, target: self, action: #selector(newTapped))
        plus.frame = NSRect(x: frame.width - 28, y: frame.height - 26, width: 18, height: 18)
        plus.autoresizingMask = [.minYMargin, .minXMargin]
        plus.toolTip = "New note (Cmd+T)"
        clip.addSubview(plus)

        scroll.frame = NSRect(x: 0, y: 8, width: frame.width, height: frame.height - 38)
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.scrollerStyle = .overlay          // slim, auto-hiding
        scroll.autohidesScrollers = true
        scroll.verticalScrollElasticity = .allowed
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = Style.drawerRowGap
        stack.edgeInsets = NSEdgeInsets(top: 2, left: 0, bottom: 8, right: 0)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
        clip.addSubview(scroll)

        // Resize grip: the drawer's right edge, drag to widen or narrow.
        let edge = DrawerTab(frame: NSRect(x: frame.width - 6, y: 0, width: 6, height: frame.height))
        edge.autoresizingMask = [.minXMargin, .height]
        edge.drawsBar = false
        edge.onDrag = { [weak self] dx in self?.onResize?(dx) }
        edge.onDragEnd = { [weak self] in self?.onResizeEnd?() }
        addSubview(edge)
    }
    required init?(coder: NSCoder) { fatalError("unused") }

    @objc private func newTapped() { onNew?() }

    /// Rebuild the rows from the current ordered list.
    func reload(entries: [(id: String, title: String)], currentID: String) {
        rows.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        rows = entries.map { e in
            let r = DrawerRow(id: e.id, title: e.title)
            r.isCurrent = e.id == currentID
            r.translatesAutoresizingMaskIntoConstraints = false
            r.heightAnchor.constraint(equalToConstant: Style.drawerRowH).isActive = true
            r.onOpen = { [weak self] in self?.onOpen?(e.id) }
            r.onDelete = { [weak self] in self?.onDelete?(e.id, e.title) }
            r.onSwipeOpened = { [weak self, weak r] in
                self?.rows.forEach { if $0 !== r { $0.setSwipe(open: false) } }
            }
            r.onDragBegan = { [weak self] in self?.dropIndex = nil }
            r.onDragMoved = { [weak self, weak r] p in
                guard let self, let r else { return }
                self.trackDrag(of: r, at: p)
            }
            r.onDragEnded = { [weak self, weak r] moved in
                guard let self, let r else { return }
                self.finishDrag(of: r, moved: moved)
            }
            return r
        }
        rows.forEach { stack.addArrangedSubview($0) }
        for r in rows { r.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
    }

    /// Where a dragged row would land: the slot whose top is nearest the
    /// mouse, drawn as a thin line between rows (or under the last one).
    private func trackDrag(of row: DrawerRow, at windowPoint: NSPoint) {
        let p = stack.convert(windowPoint, from: nil)          // flipped: y grows downward
        var idx = rows.filter { $0.frame.midY < p.y }.count
        idx = max(0, min(rows.count, idx))
        dropIndex = idx
        let y = idx < rows.count ? rows[idx].frame.minY - Style.drawerRowGap / 2
                                 : (rows.last?.frame.maxY ?? 0) + Style.drawerRowGap / 2
        if marker == nil {
            let m = NSView()
            m.wantsLayer = true
            m.layer?.backgroundColor = Style.dropMarkerColor.cgColor
            m.layer?.cornerRadius = 1
            stack.addSubview(m)
            marker = m
        }
        marker?.frame = NSRect(x: 0, y: y - 1, width: stack.bounds.width - 8, height: 2)
    }

    private func finishDrag(of row: DrawerRow, moved: Bool) {
        marker?.removeFromSuperview()
        guard moved, let to = dropIndex,
              let from = rows.firstIndex(where: { $0 === row }) else { return }
        var ids = rows.map(\.noteID)
        let id = ids.remove(at: from)
        let insertAt = to > from ? to - 1 : to
        ids.insert(id, at: max(0, min(ids.count, insertAt)))
        guard ids != rows.map(\.noteID) else { return }
        onReorder?(ids)
    }
}

enum DockSide { case left, right }

// MARK: - One note

/// Owns a single post-it window: the glass, the text view, the top-strip
/// controls, and its persistence. Reports lifecycle back to the manager.
final class NoteController: NSObject, NSTextViewDelegate, NSWindowDelegate {
    let id: String
    private weak var manager: NotesManager?
    private let store: NoteStore

    private var window: GlassWindow!
    // The note's translucent base: real Liquid Glass on macOS 26, an
    // NSVisualEffectView blur on older systems.
    private var glass: NSView!
    // Fallback-only: the tint layer sitting over the blur (real glass tints
    // itself via tintColor).
    private weak var fallbackTint: NSView?
    private var sizeLabel: NSTextField!
    private var copyToast: ClickThroughLabel!
    private var copyToastHide: DispatchWorkItem?
    private var container: NSView!
    // The note body: one or more side-by-side columns, each a scroll view over
    // a vertical stack of block views (GrowingTextView for freeform text,
    // SectionView for folds). A plain note has exactly one column; conjoined
    // notes have more, split by draggable dividers.
    private var columnsHost: ColumnsHost!
    // The slide-in note list and its handle (see Style.drawer*).
    private var drawer: NoteDrawer!
    private var drawerTab: DrawerTab!
    private var drawerOpen = false
    private var drawerEscMonitor: Any?
    private static let drawerWidthKey = "DrawerWidth"
    private var drawerWidth: CGFloat = {
        let w = CGFloat(UserDefaults.standard.double(forKey: "DrawerWidth"))
        return w >= Style.drawerMinWidth ? w : Style.drawerWidth
    }()
    private var columns: [NoteColumn] = []
    private var dividers: [ColumnDivider] = []
    // Per-column width fractions (parallel to `columns`, sums to 1). Equal by
    // default; dragging a divider reshapes them, and they persist in the file.
    private var colWeights: [CGFloat] = []
    // The translucent affordance shown while another note hovers over an edge.
    private weak var dockGlow: NSView?
    // Section titles edit through this one custom field editor (handed to the
    // window on demand) so a drag off a selected title can move the section.
    private var titleEditor: TitleFieldEditor?
    // The line showing where a dragged section will land; alive only mid-drag.
    private weak var dropMarker: NSView?
    // Where a fold dragged in from *another* note would land. Set while that
    // drag hovers this note, consumed when it's dropped.
    private var pendingDrop: SectionDrop?
    // The text view the user is currently editing — font changes target it.
    private weak var activeText: NSTextView?
    // Set while the cursor lives in a section title instead — the font
    // stepper, swatches, and ▸ button aim at that section's header.
    private weak var activeTitleSection: SectionView?
    private var fontSize: CGFloat
    // The size new typing should use right now. We enforce it on every edit
    // because AppKit likes to reset typing attributes to the surrounding text.
    private var currentFont = Style.noteFont(Style.defaultFont)
    // The active ink swatch; nil = default white. Enforced on every edit the
    // same way as the font, so the surrounding text never hijacks the color.
    private var ink: NSColor?
    // True while applyInk itself moves focus/selection, so the cursor-follows
    // sync doesn't immediately overwrite a just-picked swatch.
    private var adoptingInkSuppressed = false
    private var inkButtons: [NSButton] = []
    // The hollow ring the swatches slide out from; its center fills with the
    // active ink so the chosen color stays visible while the tray is closed.
    private var inkRing: NSButton!
    // Pill behind the ring; lights when the column is open, same as SizeButton.
    private var inkTab: InkTab!
    // The swatches' glass column under the ring, and the size button's menu.
    private var inkPanel: HangingPanel!
    private var sizeButton: SizeButton!
    private var sizeMenu: HangingPanel?
    private var sizeRows: [SizeRow] = []
    private var sizeScroll: NSScrollView?
    private var sizeMenuOpen = false { didSet { updateStripFade() } }
    private var sizeMenuMonitor: Any?
    private var sizeZone: HoverZone!
    private var strip: NSView!
    private var meetingButton: NSButton?
    private var inkTrayExpanded = false { didSet { updateStripFade() } }
    private var pointerOnStrip = false { didSet { updateStripFade() } }
    // The last single trigger character typed, so a second tap of the same one
    // can fire its double-tap shortcut (RR/GG/BB/WW ink, ## section). When the
    // first tap replaced a selection, `replaced` keeps that text so the fired
    // shortcut can restore it and act on it instead of leaving it deleted —
    // select a line, type RR, and the line turns red rather than vanishing.
    private var pendingShortcut: (char: Character, location: Int,
                                  tv: ObjectIdentifier, replaced: NSAttributedString?)?
    // Sentence auto-cap memory: `lastAutoCap` is where the last capital was
    // put in. If that letter is later seen lowercase again (⌘Z, or fixed by
    // hand) the spot moves to `autoCapBypass`, and finishing a word that
    // starts there leaves it alone — the "no, I meant lowercase" pattern.
    private var lastAutoCap: (tv: ObjectIdentifier, location: Int)?
    private var autoCapBypass: (tv: ObjectIdentifier, location: Int)?
    // True while a case-fix branch below re-enters the delegate through
    // shouldChangeText: the inner call must insert exactly what it was given
    // (no shortcut arming, no second case flip — the flips recurse forever).
    private var applyingCaseFix = false
    // Set when the note is being deleted so windowWillClose skips the save.
    private var discarding = false

    init(data: NoteData, manager: NotesManager) {
        self.id = data.id
        self.manager = manager
        self.store = NoteStore(id: data.id)
        self.fontSize = min(max(data.fontSize, Style.minFont), Style.maxFont)
        super.init()
        build(with: data)
    }

    var windowRef: NSWindow { window }

    private func build(with data: NoteData) {
        let size = Style.defaultSize
        window = GlassWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .closable, .resizable],
            backing: .buffered, defer: false)
        // Programmatic NSWindows default to releasing themselves on close
        // while the controller also holds a strong reference; keep ownership
        // with ARC so closing a note can't over-release the window.
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = true
        window.level = .normal
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.appearance = NSAppearance(named: .darkAqua)

        // ---- Liquid Glass base (macOS 26) or a translucent blur fallback ----
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView(frame: window.contentLayoutRect)
            g.cornerRadius = Style.cornerRadius
            g.tintColor = Style.idleTint
            // Temporary look: Apple's clear liquid glass, stock. The private
            // content-lensing knob is off, and the grain layer is not added
            // below, so the glass itself is what shows.
            g.style = .clear
            // The glass paints a soft shadow/edge around its rounded shape.
            // The window has no shadow of its own, so that spill lands on the
            // window's square surface and reads as a faint hard-cornered block
            // in each corner notch. Clipping the view to the same rounded rect
            // throws the spill away.
            g.wantsLayer = true
            g.layer?.cornerRadius = Style.cornerRadius
            g.layer?.cornerCurve = .continuous
            g.layer?.masksToBounds = true
            glass = g
        } else {
            let v = NSVisualEffectView(frame: window.contentLayoutRect)
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            v.wantsLayer = true
            v.layer?.cornerRadius = Style.cornerRadius
            v.layer?.masksToBounds = true
            let tint = NSView(frame: v.bounds)
            tint.autoresizingMask = [.width, .height]
            tint.wantsLayer = true
            tint.layer?.backgroundColor = Style.idleTint.cgColor
            v.addSubview(tint)
            fallbackTint = tint
            glass = v
        }
        glass.autoresizingMask = [.width, .height]
        glass.appearance = NSAppearance(named: .darkAqua)

        container = NSView(frame: glass.bounds)
        container.autoresizingMask = [.width, .height]

        // ---- top strip (controls float above the text) ----
        strip = NSView(frame: NSRect(x: 0, y: container.bounds.height - Style.stripHeight,
                                     width: container.bounds.width, height: Style.stripHeight))
        strip.autoresizingMask = [.width, .minYMargin]
        // The strip stays invisible until the pointer is over it, then fades in.
        strip.wantsLayer = true
        strip.alphaValue = 0

        // Left to right: "+" new note, ▸ section, ink ring, size button.
        let plus = chromeButton("+", size: 20, fontSize: 18)
        plus.frame = NSRect(x: 12, y: (Style.stripHeight - 20) / 2, width: 20, height: 20)
        plus.autoresizingMask = [.maxXMargin, .minYMargin]
        plus.target = self
        plus.action = #selector(newNote)
        plus.toolTip = "New note (Cmd+T)"
        strip.addSubview(plus)

        // insert-section — a right-facing chevron that splits the text at the
        // cursor and drops a collapsible section (title + foldable body) there.
        let sectionBtn = symbolButton("chevron.right", point: 12,
                                      action: #selector(insertSection as () -> Void))
        sectionBtn.frame = NSRect(x: 38, y: (Style.stripHeight - 16) / 2, width: 16, height: 16)
        sectionBtn.autoresizingMask = [.maxXMargin, .minYMargin]
        sectionBtn.toolTip = "Add a collapsible section at the cursor"
        strip.addSubview(sectionBtn)

        // ink ring — a hollow ring; hover it and a thin glass column drops
        // out of the strip beneath it holding the three swatches, tucking
        // back up when the mouse leaves. Click a swatch to ink the selection /
        // typing color, click the ring to go back to the default white. The
        // ring's center fills with the active ink while the column is closed.
        // The tab behind the ring is the same 22pt pill as the size button, so
        // when the column is open they join with no gap.
        let ringX: CGFloat = 62
        let tabX = ringX + 6 - Style.inkPanelWidth / 2
        inkTab = InkTab(frame: NSRect(x: tabX, y: Style.panelAttach,
                                      width: Style.inkPanelWidth, height: Style.tabHeight))
        inkTab.autoresizingMask = [.maxXMargin, .minYMargin]
        strip.addSubview(inkTab)

        let dotY = (Style.stripHeight - 12) / 2
        inkRing = inkButton(at: NSPoint(x: ringX, y: dotY), action: #selector(inkRingTapped))
        inkRing.layer?.borderWidth = 1.5
        inkRing.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.55).cgColor
        inkRing.toolTip = "Default white — click to clear the ink"
        strip.addSubview(inkRing)

        // Hovering the tab (not just the 12pt ring) drops the column.
        // Click-through, so the ring underneath still gets every click.
        let ringZone = HoverZone(frame: inkTab.frame)
        ringZone.autoresizingMask = [.maxXMargin, .minYMargin]
        ringZone.onEnter = { [weak self] in self?.setInkTray(expanded: true) }
        strip.addSubview(ringZone)

        let inkH = 8 + CGFloat(Style.inks.count) * 12
                   + CGFloat(Style.inks.count - 1) * Style.inkDotGap + 8
        inkPanel = HangingPanel(frame: NSRect(x: tabX,
                                              y: container.bounds.height - Style.stripHeight - inkH + Style.panelAttach + Style.panelTuck,
                                              width: Style.inkPanelWidth, height: inkH))
        inkPanel.autoresizingMask = [.maxXMargin, .minYMargin]
        inkPanel.isHidden = true
        inkPanel.alphaValue = 0
        for (i, inkDef) in Style.inks.enumerated() {
            let y = inkH - 8 - 12 - CGFloat(i) * (12 + Style.inkDotGap)   // top down
            let dot = inkButton(at: NSPoint(x: (Style.inkPanelWidth - 12) / 2, y: y),
                                action: #selector(inkTapped(_:)))
            dot.layer?.backgroundColor = inkDef.color.cgColor
            dot.layer?.borderWidth = 1
            dot.layer?.borderColor = NSColor(calibratedWhite: 1, alpha: 0.35).cgColor
            dot.tag = i
            dot.toolTip = "\(inkDef.name) ink"
            dot.autoresizingMask = [.maxXMargin]
            inkPanel.content.addSubview(dot)
            inkButtons.append(dot)
        }

        // size button — chevrons + readout as one control; hover drops the
        // size menu (same as the ink ring). The readout follows the cursor.
        sizeButton = SizeButton(frame: NSRect(x: 82, y: Style.panelAttach,
                                              width: Style.sizeMenuWidth, height: Style.tabHeight))
        sizeButton.autoresizingMask = [.maxXMargin, .minYMargin]
        sizeButton.onHover = { [weak self] in self?.setSizeMenu(open: true) }
        sizeLabel = sizeButton.label
        sizeLabel.stringValue = "\(Style.sizeRank(fontSize))"
        strip.addSubview(sizeButton)

        // Pixel bubble: start a meeting. Same mark as the menu-bar glyph,
        // same launch as the Start meeting item. Hidden if Whisper.app is gone.
        let meet = bareButton(frame: NSRect(x: strip.bounds.width - 48,
                                            y: (Style.stripHeight - 14) / 2,
                                            width: 14, height: 14),
                              target: self, action: #selector(startMeeting))
        meet.imagePosition = .imageOnly
        meet.imageScaling = .scaleNone
        meet.image = speechBubbleImage(size: 14, pixel: 14 / 16)
        meet.contentTintColor = Style.chromeColor
        meet.autoresizingMask = [.minXMargin, .minYMargin]
        meet.toolTip = "Start meeting"
        meet.isHidden = !whisperAppExists()
        strip.addSubview(meet)
        meetingButton = meet

        // "✕" close, top-right
        let close = chromeButton("✕", size: 18, fontSize: 12)
        close.frame = NSRect(x: strip.bounds.width - 26, y: (Style.stripHeight - 18) / 2,
                             width: 18, height: 18)
        close.autoresizingMask = [.minXMargin, .minYMargin]
        close.target = self
        close.action = #selector(closeNote)
        close.toolTip = "Close note (Cmd+W)"
        strip.addSubview(close)

        // Click-through, so every button under it still gets its clicks.
        let stripZone = HoverZone(frame: strip.bounds)
        stripZone.autoresizingMask = [.width, .height]
        stripZone.onEnter = { [weak self] in self?.pointerOnStrip = true }
        stripZone.onExit  = { [weak self] in self?.pointerOnStrip = false }
        strip.addSubview(stripZone)

        container.addSubview(strip)

        // ---- side-by-side columns below the strip ----
        let contentRect = NSRect(x: Style.padding, y: Style.padding,
                                 width: container.bounds.width - Style.padding * 2,
                                 height: container.bounds.height - Style.stripHeight - Style.padding)
        columnsHost = ColumnsHost(frame: contentRect)
        columnsHost.autoresizingMask = [.width, .height]
        columnsHost.relayout = { [weak self] in self?.layoutColumns() }
        container.addSubview(columnsHost)

        // ---- note drawer: starts tucked away past the left edge ----
        let drawerH = container.bounds.height - Style.stripHeight
                      - Style.drawerInsetTop - Style.drawerInsetBot
        drawer = NoteDrawer(frame: NSRect(x: -drawerWidth, y: Style.drawerInsetBot,
                                          width: drawerWidth, height: drawerH))
        drawer.autoresizingMask = [.height, .maxXMargin]
        drawer.isHidden = true
        drawer.onOpen = { [weak self] id in self?.manager?.openNote(id: id) }
        drawer.onDelete = { [weak self] id, title in self?.manager?.confirmDelete(id: id, title: title) }
        drawer.onNew = { [weak self] in
            guard let self else { return }
            self.manager?.newNote(beside: self)
        }
        drawer.onReorder = { [weak self] ids in self?.manager?.setNoteOrder(ids) }
        drawer.onResize = { [weak self] dx in self?.resizeDrawer(by: dx) }
        drawer.onResizeEnd = { [weak self] in self?.saveDrawerWidth() }
        container.addSubview(drawer)

        let tabH = Style.drawerTabH
        drawerTab = DrawerTab(frame: NSRect(x: 2, y: (contentRect.height - tabH) / 2 + Style.padding,
                                            width: 10, height: tabH))
        drawerTab.autoresizingMask = [.minYMargin, .maxYMargin, .maxXMargin]
        drawerTab.toolTip = "Show all notes (Cmd+S)"
        drawerTab.onTap = { [weak self] in self?.toggleDrawer() }
        drawerTab.onDrag = { [weak self] dx in
            guard let self, self.drawerOpen else { return }
            self.resizeDrawer(by: dx)
        }
        drawerTab.onDragEnd = { [weak self] in self?.saveDrawerWidth() }
        container.addSubview(drawerTab)

        // The swatch column sits above the body so its dots take the clicks.
        // Its hover zone spans ring + column; leaving it tucks the column up.
        container.addSubview(inkPanel)
        let trayZone = HoverZone(frame: NSRect(x: inkPanel.frame.minX - 6,
                                               y: inkPanel.frame.minY - 4,
                                               width: inkPanel.frame.width + 12,
                                               height: container.bounds.height - inkPanel.frame.minY + 4))
        trayZone.autoresizingMask = [.maxXMargin, .minYMargin]
        trayZone.onExit = { [weak self] in self?.setInkTray(expanded: false) }
        container.addSubview(trayZone)

        // Size menu hover zone: exists from the start so leaving always
        // closes, even on the first open (a zone added under the cursor
        // would miss that exit). Covers the 10-row column + the button.
        let sizeH = min(CGFloat(Style.sizeMenuVisible) * Style.sizeRowHeight + 12,
                        container.bounds.height - Style.stripHeight - Style.cornerRadius)
        let sizeY = container.bounds.height - Style.stripHeight - sizeH
                    + Style.panelAttach + Style.panelTuck
        sizeZone = HoverZone(frame: NSRect(x: sizeButton.frame.minX - 6,
                                           y: sizeY - 4,
                                           width: Style.sizeMenuWidth + 12,
                                           height: container.bounds.height - (sizeY - 4)))
        sizeZone.autoresizingMask = [.maxXMargin, .minYMargin]
        sizeZone.onExit = { [weak self] in self?.setSizeMenu(open: false) }
        container.addSubview(sizeZone)

        // Strip sits in front of the hanging panels so the chevrons / ring
        // draw on top of the glass tab.
        container.addSubview(strip)

        // Copy confirmation: sits in the bottom padding, math-green, fades
        // out on its own. Click-through so it never steals a window drag.
        copyToast = ClickThroughLabel(labelWithString: "")
        copyToast.frame = NSRect(x: Style.padding, y: 2,
                                 width: container.bounds.width - Style.padding * 2, height: 13)
        copyToast.font = NSFont.systemFont(ofSize: 10, weight: .medium)
        copyToast.textColor = Style.mathResultColor
        copyToast.alignment = .center
        copyToast.autoresizingMask = [.width, .maxYMargin]
        copyToast.wantsLayer = true
        copyToast.alphaValue = 0
        copyToast.isHidden = true
        container.addSubview(copyToast)

        currentFont = Style.noteFont(fontSize)
        for blocks in data.resolvedColumns {
            insertColumn(makeColumn(blocks: blocks), at: columns.count)
        }
        if let w = data.columnWeights, w.count == columns.count, w.allSatisfy({ $0 > 0 }) {
            let sum = w.reduce(0, +)
            colWeights = w.map { $0 / sum }
        }
        layoutColumns()

        // The UI must sit BESIDE the glass, never inside it: anything handed
        // to NSGlassEffectView as contentView becomes part of the pane the
        // edge lens refracts, so buttons, grips, and colored text near an
        // edge get bent into ghost smears. Stacked above as a sibling, the
        // lens bends only the desktop behind the window.
        container.frame = glass.frame
        container.autoresizingMask = [.width, .height]
        // The glass's mask no longer clips the UI, so the container clips
        // itself to the same rounded shape (keeps the drawer and columns
        // from overhanging the corners).
        container.wantsLayer = true
        container.layer?.cornerRadius = Style.cornerRadius
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true
        let root = NSView(frame: window.contentLayoutRect)
        root.autoresizesSubviews = true
        root.addSubview(glass)
        // Temporary: grain is not added, so the clear glass shows on its own.
        let edge = EdgeLightView(frame: glass.frame)
        edge.autoresizingMask = [.width, .height]
        root.addSubview(edge)
        root.addSubview(container)
        window.contentView = root
        window.delegate = self

        // position: restore saved frame (pulled back onto a screen), else center
        if data.frame.count == 4 {
            let saved = NSRect(x: data.frame[0], y: data.frame[1],
                               width: data.frame[2], height: data.frame[3])
            window.setFrame(NoteController.onScreen(saved), display: false)
        } else {
            window.center()
        }
        window.makeKeyAndOrderFront(nil)
        // Back onto the desktop it was on when it was saved.
        if let space = data.space { Spaces.move(window, to: space) }
        if let first = firstTextView() {
            window.makeFirstResponder(first)
            activeText = first
        }
        applyTint(focused: window.isKeyWindow)

        // Watch every text-view selection change to catch the window's field
        // editor: section titles edit through it, and it never routes the
        // NSTextView delegate hooks the body blocks use — this is how clicking
        // into a title aims the font controls at it and updates the readout.
        NotificationCenter.default.addObserver(
            self, selector: #selector(anySelectionChanged(_:)),
            name: NSTextView.didChangeSelectionNotification, object: nil)

        // Dragging a note to another desktop in Mission Control doesn't move
        // its frame, so a Space switch is the cue to re-save which one it's on.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    @objc private func spaceChanged() { saveDebounced() }

    deinit {
        copyToastHide?.cancel()
        // Local event monitors are process-global: a note closed with the
        // drawer (or size menu) open would otherwise leave a live keyDown
        // handler behind for the rest of the login session.
        if let mon = drawerEscMonitor { NSEvent.removeMonitor(mon) }
        if let mon = sizeMenuMonitor { NSEvent.removeMonitor(mon) }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    /// Which way the last new note stepped. -1 is left, and left is the
    /// start. The step keeps going that way until the next note would leave
    /// the screen, then it turns around. That is the zigzag.
    private static let popDirectionKey = "NotePopDirection"
    /// A bit more than an inch (72pt), so each new note clears the last one.
    private static let popStep: CGFloat = 108

    /// Where a new note spawned from this one should sit. Same size, same
    /// vertical spot, `popStep` to the left until that runs off the left edge,
    /// then the same step to the right until the right edge, then left again.
    func frameForNotePoppedOut() -> [CGFloat] {
        let f = window.frame
        let step = Self.popStep
        var dir = UserDefaults.standard.integer(forKey: Self.popDirectionKey)
        if dir == 0 { dir = -1 }
        let vis = (window.screen ?? NSScreen.main)?.visibleFrame
        func fits(_ x: CGFloat) -> Bool {
            guard let vis else { return true }
            return x >= vis.minX && x + f.size.width <= vis.maxX
        }
        var x = f.origin.x + CGFloat(dir) * step
        if !fits(x) {
            let turned = -dir
            let other = f.origin.x + CGFloat(turned) * step
            if fits(other) {
                dir = turned
                x = other
            }
        }
        UserDefaults.standard.set(dir, forKey: Self.popDirectionKey)
        let placed = Self.onScreen(NSRect(x: x, y: f.origin.y,
                                          width: f.size.width, height: f.size.height))
        return [placed.origin.x, placed.origin.y, placed.size.width, placed.size.height]
    }

    /// Pull a saved frame back onto a screen, so a note can never restore to a
    /// spot you can't reach (a display that's gone, or a frame that a buggy
    /// drag once saved off-screen). "On screen" means at least a ~40pt band of
    /// the note is visible somewhere.
    private static func onScreen(_ f: NSRect) -> NSRect {
        let screens = NSScreen.screens
        if screens.contains(where: { $0.visibleFrame.intersects(f.insetBy(dx: 40, dy: 40)) }) {
            return f
        }
        guard let vis = (NSScreen.main ?? screens.first)?.visibleFrame else { return f }
        var g = f
        g.origin.x = min(max(g.origin.x, vis.minX), max(vis.maxX - g.width, vis.minX))
        g.origin.y = min(max(g.origin.y, vis.minY), max(vis.maxY - g.height, vis.minY))
        return g
    }

    /// If the selection landed in the field editor of one of our section
    /// titles, mark that section active and show its font size in the readout.
    @objc private func anySelectionChanged(_ note: Notification) {
        guard let fe = note.object as? NSTextView, fe.isFieldEditor,
              fe.window === window,
              let field = fe.delegate as? NSTextField,
              let section = allBlockViews.compactMap({ $0 as? SectionView })
                  .first(where: { $0.ownsTitleField(field) }) else { return }
        copySelectionIfChosen(fe)
        activeTitleSection = section
        sizeLabel.stringValue = "\(Style.sizeRank(section.titleFontSize))"
        // Ink follows the cursor into headers too: landing in a colored title
        // makes its ink active so the ring/swatches track along, same as
        // landing in colored body text.
        if !adoptingInkSuppressed { adoptInk(at: Style.inkColor(named: section.titleInk)) }
    }

    // MARK: block view factories

    private func makeTextView(from block: Block) -> GrowingTextView {
        let tv = GrowingTextView.make(delegate: self, fontSize: fontSize)
        tv.load(rtfData: block.rtfData, plain: block.text, images: block.images, fontSize: fontSize)
        return tv
    }

    private func makeSectionView(from block: Block) -> SectionView {
        let section = SectionView(block: block, fontSize: fontSize, textDelegate: self,
                    onChange: { [weak self] in self?.saveDebounced() },
                    onDelete: { [weak self] section in self?.removeSection(section) },
                    onTitleFontStep: { [weak self] section, delta in
                        self?.changeTitleFont(of: section, by: delta)
                    },
                    onTitleShortcut: { [weak self] section, ch in
                        self?.runTitleShortcut(ch, in: section)
                    },
                    onTitleReturn: { [weak self] section in
                        self?.exitTitle(below: section)
                    })
        section.onDragOut = { [weak self] s in self?.dragSection(s) }
        return section
    }

    // MARK: columns & dividers

    /// Build one column and populate it with block views.
    private func makeColumn(blocks: [Block]) -> NoteColumn {
        let col = NoteColumn()
        col.grip.onDragOut = { [weak self, weak col] event in
            guard let self, let col else { return }
            self.dragOutColumn(col, with: event)
        }
        for block in blocks {
            switch block.kind {
            case .text:    appendBlockView(makeTextView(from: block), in: col)
            case .section: appendBlockView(makeSectionView(from: block), in: col)
            }
        }
        ensureNonEmpty(col)
        return col
    }

    private func insertColumn(_ col: NoteColumn, at index: Int) {
        columnsHost.addSubview(col.view)
        columns.insert(col, at: index)
    }

    /// Manual side-by-side layout: column widths follow `colWeights` (equal
    /// until a divider drag reshapes them), with a draggable gutter between
    /// neighbors. Also maintains the window's minimum size so columns can't be
    /// crushed below usability.
    private func layoutColumns() {
        let n = columns.count
        guard n > 0, columnsHost != nil else { return }

        if colWeights.count != n {
            colWeights = Array(repeating: 1 / CGFloat(n), count: n)
        }

        // Keep exactly one divider between each pair of columns.
        while dividers.count > n - 1 { dividers.removeLast().removeFromSuperview() }
        while dividers.count < n - 1 {
            let d = ColumnDivider()
            let idx = dividers.count                    // gap between columns idx and idx+1
            d.onDrag = { [weak self] dx in self?.dragDivider(at: idx, by: dx) }
            d.onDragEnd = { [weak self] in self?.saveDebounced() }
            columnsHost.addSubview(d)
            dividers.append(d)
        }

        let bounds = columnsHost.bounds
        let gutter = Style.padding * 2 + 1              // padding | 1px line | padding
        let widths = resolvedWidths(avail: bounds.width - gutter * CGFloat(n - 1))
        var x: CGFloat = 0
        for (i, col) in columns.enumerated() {
            col.view.frame = NSRect(x: x, y: 0, width: widths[i], height: bounds.height)
            col.layout(gripVisible: n > 1)
            if i < n - 1 {
                dividers[i].frame = NSRect(x: x + widths[i], y: 0,
                                           width: gutter, height: bounds.height)
                dividers[i].needsDisplay = true
            }
            x += widths[i] + gutter
        }
        window.contentMinSize = NSSize(
            width: CGFloat(n) * Style.minColumnWidth
                + gutter * CGFloat(n - 1) + Style.padding * 2,
            height: 200)
    }

    /// Weights resolved to pixel widths: each column takes its fraction of the
    /// available run, then any column squeezed under the minimum claws width
    /// back from the ones with slack, so shrinking the window never crushes a
    /// narrow column while a wide one has room to give.
    private func resolvedWidths(avail: CGFloat) -> [CGFloat] {
        let n = colWeights.count
        let minW = Style.minColumnWidth
        guard avail > minW * CGFloat(n) else {
            return Array(repeating: max(avail / CGFloat(n), 0), count: n)
        }
        var w = colWeights.map { $0 * avail }
        for _ in 0..<n {
            let short = w.indices.filter { w[$0] < minW }
            if short.isEmpty { break }
            var need: CGFloat = 0
            for i in short { need += minW - w[i]; w[i] = minW }
            let slack = w.indices.filter { w[$0] > minW }
            let total = slack.reduce(0) { $0 + (w[$1] - minW) }
            guard total > 0 else { break }
            for i in slack { w[i] -= need * (w[i] - minW) / total }
        }
        return w
    }

    /// Trade width across divider `i`: the column on its left grows by `dx`
    /// and the one on its right shrinks (or vice versa), both clamped at the
    /// minimum column width. Only the two neighbors move — the rest of the
    /// note doesn't reflow.
    private func dragDivider(at i: Int, by dx: CGFloat) {
        let n = columns.count
        guard n > 1, i < n - 1, dx != 0 else { return }
        let gutter = Style.padding * 2 + 1
        let avail = columnsHost.bounds.width - gutter * CGFloat(n - 1)
        guard avail > 0 else { return }
        let minW = Style.minColumnWidth
        let pair = (colWeights[i] + colWeights[i + 1]) * avail
        guard pair >= minW * 2 else { return }
        let left = min(max(colWeights[i] * avail + dx, minW), pair - minW)
        colWeights[i] = left / avail
        colWeights[i + 1] = (pair - left) / avail
        layoutColumns()
    }

    /// Tear a column out into its own free-floating note (un-join): remove it
    /// from this window, shrink to fit what's left, and spawn a new note under
    /// the cursor that follows the mouse until the button lifts. The follow is
    /// a manual tracking loop on this window's event stream — handing the drag
    /// to the new window (performDrag) flings it, because the gesture's events
    /// live in this window's coordinates.
    private func dragOutColumn(_ col: NoteColumn, with event: NSEvent) {
        guard columns.count > 1, let idx = columns.firstIndex(where: { $0 === col }) else { return }
        let blocks = blockViews(in: col).map { $0.asBlock() }
        let colW = col.view.frame.width + Style.padding * 2 + 1   // its share incl. one gutter
        if let at = activeText, column(containing: at) === col { activeText = nil }
        if let s = activeTitleSection, column(containing: s) === col { activeTitleSection = nil }
        columns.remove(at: idx)
        col.view.removeFromSuperview()
        // Drop the departed column's weight; renormalizing the rest keeps
        // their pixel widths, since the window shrinks by exactly its share.
        if colWeights.indices.contains(idx) {
            colWeights.remove(at: idx)
            let sum = colWeights.reduce(0, +)
            if sum > 0 { colWeights = colWeights.map { $0 / sum } }
        }

        // Shrink around the departed column: pulling the leftmost one keeps
        // the right edge fixed, any other keeps the left edge fixed.
        var f = window.frame
        f.size.width -= colW
        if idx == 0 { f.origin.x += colW }
        window.setFrame(f, display: true)
        layoutColumns()
        saveDebounced()

        guard let fresh = manager?.spawnExtractedNote(
            blocks: blocks, fontSize: fontSize,
            size: NSSize(width: colW, height: f.height)) else { return }

        // Ride out the rest of the gesture: keep the new note glued under the
        // cursor until the button lifts. Docking stays suppressed so the torn
        // column can't instantly re-merge into the note it just left.
        let newWin = fresh.windowRef
        let size = newWin.frame.size
        manager?.dockingSuppressed = true
        while NSEvent.pressedMouseButtons & 1 != 0 {
            _ = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp],
                                 until: Date().addingTimeInterval(0.03),
                                 inMode: .eventTracking, dequeue: true)
            let m = NSEvent.mouseLocation
            newWin.setFrameOrigin(NSPoint(x: m.x - size.width / 2,
                                          y: m.y - size.height + 20))
        }
        manager?.dockingSuppressed = false
        fresh.focus()
    }

    /// The note's content as per-column block lists (for a dock-merge handoff).
    func snapshotColumns() -> [[Block]] {
        columns.map { blockViews(in: $0).map { $0.asBlock() } }
    }

    /// The pixel width of each column right now — what the arrivals of a merge
    /// are measured against so the combined note keeps their proportions.
    func columnWidths() -> [CGFloat] { columns.map { $0.view.frame.width } }

    /// Take on another note's columns (a dock-merge): insert them on `side` and
    /// re-share the width this window already has. The merged note stays the
    /// size it was — dropping one note onto another shouldn't stretch a window
    /// across the screen — so the columns just get proportionally narrower.
    func adoptColumns(_ cols: [[Block]], on side: DockSide, arriving: [CGFloat]) {
        let oldWidths = columnWidths()
        let fresh = cols.map { makeColumn(blocks: $0) }
        for (i, col) in fresh.enumerated() {
            insertColumn(col, at: side == .left ? i : columns.count)
        }
        // Weights follow what each column was before the merge, so a wide note
        // that swallows a narrow one still reads as wide-plus-narrow.
        let newWs = arriving.count == fresh.count
            ? arriving
            : Array(repeating: oldWidths.first ?? Style.minColumnWidth, count: fresh.count)
        let ordered = side == .left ? newWs + oldWidths : oldWidths + newWs
        let sum = ordered.reduce(0, +)
        if sum > 0 { colWeights = ordered.map { $0 / sum } }
        growToFitColumns()
        layoutColumns()
        showDockGlow(nil)
        if let tv = fresh.first.flatMap({ blockViews(in: $0).first?.primaryTextView }) {
            window.makeFirstResponder(tv)
            activeText = tv
        }
        saveDebounced()
    }

    /// Widen the window only if the columns it now holds can't fit at their
    /// minimum width — the one case where a merge is allowed to change the
    /// size, since the alternative is columns too narrow to read.
    private func growToFitColumns() {
        let n = columns.count
        let gutter = Style.padding * 2 + 1
        let need = CGFloat(n) * Style.minColumnWidth
            + gutter * CGFloat(n - 1) + Style.padding * 2
        guard window.frame.width < need else { return }
        var f = window.frame
        f.size.width = need
        window.setFrame(f, display: true)
    }

    /// Show (or clear, with nil) the edge glow that marks where a dragged note
    /// will dock when released: a gradient, brightest at the edge and fading
    /// inward toward the content.
    func showDockGlow(_ side: DockSide?) {
        dockGlow?.removeFromSuperview()
        guard let side else { return }
        let grad = CAGradientLayer()
        grad.colors = [Style.dockGlowColor.cgColor,
                       Style.dockGlowColor.withAlphaComponent(0).cgColor]
        grad.startPoint = CGPoint(x: side == .left ? 0 : 1, y: 0.5)
        grad.endPoint   = CGPoint(x: side == .left ? 1 : 0, y: 0.5)
        grad.cornerRadius = Style.cornerRadius
        grad.maskedCorners = side == .left
            ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
            : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        let v = NSView()
        v.layer = grad
        v.wantsLayer = true
        let b = container.bounds
        let x = side == .left ? 0 : b.width - Style.dockZoneWidth
        v.frame = NSRect(x: x, y: 0, width: Style.dockZoneWidth, height: b.height)
        container.addSubview(v)
        dockGlow = v
    }

    /// The column that owns a descendant view (a text view, section, grip…).
    private func column(containing v: NSView) -> NoteColumn? {
        columns.first { v.isDescendant(of: $0.view) }
    }

    /// The column the cursor is in — where new sections land and where the
    /// backstop toolbar actions aim. Falls back to the first column.
    private var activeColumn: NoteColumn {
        if let s = activeTitleSection, let c = column(containing: s) { return c }
        if let at = activeText, let c = column(containing: at) { return c }
        return columns[0]
    }

    // MARK: block management

    /// One column's blocks in order, viewed through the BlockView protocol so
    /// callers never type-switch on the concrete view class.
    private func blockViews(in col: NoteColumn) -> [BlockView] {
        col.stack.arrangedSubviews.compactMap { $0 as? BlockView }
    }

    /// Every block across all columns, left to right.
    private var allBlockViews: [BlockView] { columns.flatMap { blockViews(in: $0) } }

    private func appendBlockView(_ v: NSView, in col: NoteColumn) {
        col.stack.addArrangedSubview(v)
        v.widthAnchor.constraint(equalTo: col.stack.widthAnchor).isActive = true
    }

    private func insertBlockView(_ v: NSView, at index: Int, in col: NoteColumn) {
        col.stack.insertArrangedSubview(v, at: index)
        v.widthAnchor.constraint(equalTo: col.stack.widthAnchor).isActive = true
    }

    /// Guarantee a column holds at least one text block to type into.
    private func ensureNonEmpty(_ col: NoteColumn) {
        if col.stack.arrangedSubviews.isEmpty {
            appendBlockView(makeTextView(from: Block(kind: .text)), in: col)
        }
    }

    private func removeSection(_ v: SectionView) {
        guard let col = column(containing: v) else { return }
        let block = v.asBlock()
        let index = col.stack.arrangedSubviews.firstIndex(of: v) ?? 0
        if let at = activeText, v.owns(at) { activeText = nil }
        if activeTitleSection === v { activeTitleSection = nil }
        col.stack.removeArrangedSubview(v)
        v.removeFromSuperview()
        ensureNonEmpty(col)
        window.undoManager?.registerUndo(withTarget: self) { [weak col] me in
            me.restoreSection(block, at: index, in: col)
        }
        window.undoManager?.setActionName("Delete Section")
        saveDebounced()
    }

    /// Undo of a section delete: rebuild the section from its saved block and
    /// put it back where it was (registering the inverse for redo). The column
    /// is captured weakly — if it has since been torn out of this note, the
    /// undo quietly no-ops instead of resurrecting the section somewhere else.
    private func restoreSection(_ block: Block, at index: Int, in col: NoteColumn?) {
        guard let col, columns.contains(where: { $0 === col }) else { return }
        let sv = makeSectionView(from: block)
        insertBlockView(sv, at: min(index, col.stack.arrangedSubviews.count), in: col)
        window.undoManager?.registerUndo(withTarget: self) { me in
            me.removeSection(sv)
        }
        window.undoManager?.setActionName("Delete Section")
        saveDebounced()
    }

    /// Index of the block currently being edited within its column (so a new
    /// section lands right after it). Falls back to the column's last block.
    private func activeBlockIndex(in col: NoteColumn) -> Int {
        let views = blockViews(in: col)
        if let s = activeTitleSection, let i = views.firstIndex(where: { $0 === s }) { return i }
        if let at = activeText, let i = views.firstIndex(where: { $0.owns(at) }) { return i }
        return max(views.count - 1, 0)
    }

    private func firstTextView() -> NSTextView? {
        columns.first.flatMap { blockViews(in: $0).first?.primaryTextView }
    }

    /// The switcher summary: each column's first section title or non-empty
    /// text line, joined across a conjoined note's columns.
    private func currentSummary() -> String {
        columns.compactMap { col in blockViews(in: col).lazy.compactMap { $0.summaryText }.first }
            .joined(separator: " · ")
    }

    // Empty notes skip the debounced write too — moving or resizing a note
    // you never typed in shouldn't mint an "Untitled" file.
    private func saveDebounced() {
        store.scheduleSave { [weak self] in
            guard let self, !self.isEmpty else { return nil }
            return self.snapshot()
        }
    }

    @objc private func insertSection() {
        // Editing a section title → the new section goes right below that one.
        if let s = activeTitleSection { insertSection(after: s); return }
        // Cursor is in a top-level text block → split it at the cursor so the
        // new section lands exactly where you are, and text after the cursor
        // moves into a fresh text block just below it.
        let col = activeColumn
        let arranged = col.stack.arrangedSubviews
        if let tv = activeText as? GrowingTextView, let idx = arranged.firstIndex(of: tv) {
            // A live selection in the block → lift it into a new, collapsed
            // section and focus the header so you can title it.
            if tv.selectedRange().length > 0 {
                wrapSelectionInSection(in: tv, at: idx, in: col)
            } else {
                splitAndInsertSection(in: tv, at: idx, in: col)
            }
            return
        }
        // Cursor is in a section body (or nowhere) → insert right after that block.
        insertFreshSection(at: min(activeBlockIndex(in: col) + 1, arranged.count), in: col)
    }

    /// Insert a fresh section immediately after `section` and focus its title
    /// (the ## shortcut / ▸ button while editing a section header).
    private func insertSection(after section: SectionView) {
        guard let col = column(containing: section),
              let idx = col.stack.arrangedSubviews.firstIndex(of: section) else { return }
        insertFreshSection(at: idx + 1, in: col)
    }

    /// Insert an empty section at `index` and focus its title, keeping a
    /// trailing text block below the last section so there's room to type.
    private func insertFreshSection(at index: Int, in col: NoteColumn) {
        let sv = makeSectionView(from: Block(kind: .section))
        insertBlockView(sv, at: index, in: col)
        if index == col.stack.arrangedSubviews.count - 1 {
            appendBlockView(makeTextView(from: Block(kind: .text)), in: col)
        }
        sv.focusTitle()
        saveDebounced()
    }

    /// Return at the end of a section title: move the cursor onto a normal
    /// text line right below the whole section (outside the fold). Reuses the
    /// text block already sitting there — pushing its content down a line so
    /// the caret lands on a fresh empty one — or inserts a new block when the
    /// next thing is another section or the end of the column.
    private func exitTitle(below section: SectionView) {
        guard let col = column(containing: section),
              let idx = col.stack.arrangedSubviews.firstIndex(of: section) else { return }
        let next = idx + 1
        if next < col.stack.arrangedSubviews.count,
           let tv = col.stack.arrangedSubviews[next] as? GrowingTextView {
            if (tv.string as NSString).length > 0,
               tv.shouldChangeText(in: NSRange(location: 0, length: 0), replacementString: "\n") {
                tv.textStorage?.insert(
                    NSAttributedString(string: "\n", attributes: tv.typingAttributes), at: 0)
                tv.didChangeText()
            }
            tv.setSelectedRange(NSRange(location: 0, length: 0))
            window.makeFirstResponder(tv)
        } else {
            let tv = GrowingTextView.make(delegate: self, fontSize: fontSize)
            insertBlockView(tv, at: next, in: col)
            window.makeFirstResponder(tv)
        }
        saveDebounced()
    }

    /// Split `tv` at the cursor: keep the text before it, insert a new section
    /// after it, and move any text after the cursor into a new text block below.
    private func splitAndInsertSection(in tv: GrowingTextView, at index: Int, in col: NoteColumn) {
        let afterAttr: NSAttributedString
        if let ts = tv.textStorage {
            let loc = min(tv.selectedRange().location, ts.length)
            let afterRange = NSRange(location: loc, length: ts.length - loc)
            afterAttr = ts.attributedSubstring(from: afterRange)
            if afterRange.length > 0 {
                ts.deleteCharacters(in: afterRange)   // trim to text before cursor
                tv.invalidateIntrinsicContentSize()
            }
        } else {
            afterAttr = NSAttributedString(string: "")
        }

        // A text block below the section: carries the after-cursor text (or is
        // empty, giving you a fresh line to type under the fold).
        let afterView = GrowingTextView.make(delegate: self, fontSize: fontSize)
        if afterAttr.length > 0 {
            afterView.textStorage?.setAttributedString(afterAttr)
            afterView.invalidateIntrinsicContentSize()
        }
        insertBlockView(afterView, at: index + 1, in: col)
        // The section slots in between, pushing the carried text below it.
        insertFreshSection(at: index + 1, in: col)
    }

    /// Highlight text in a block and hit ▸: the selection is lifted out and
    /// becomes the body of a new, collapsed section dropped in its place, with
    /// the header focused so you can name it. Text before the selection stays in
    /// the original block; text after it moves into a fresh block below.
    private func wrapSelectionInSection(in tv: GrowingTextView, at index: Int, in col: NoteColumn) {
        guard let ts = tv.textStorage else { return }
        let sel = tv.selectedRange()
        let selRange = NSRange(location: sel.location,
                               length: min(sel.length, ts.length - sel.location))
        let selected = ts.attributedSubstring(from: selRange)

        // Text past the selection drops into a block below the new section.
        let afterLoc = selRange.location + selRange.length
        let afterAttr = ts.attributedSubstring(
            from: NSRange(location: afterLoc, length: ts.length - afterLoc))

        // Trim the original block back to the text before the selection.
        let tailRange = NSRange(location: selRange.location, length: ts.length - selRange.location)
        if tailRange.length > 0 {
            ts.deleteCharacters(in: tailRange)
            tv.invalidateIntrinsicContentSize()
        }

        let afterView = GrowingTextView.make(delegate: self, fontSize: fontSize)
        if afterAttr.length > 0 {
            afterView.textStorage?.setAttributedString(afterAttr)
            afterView.invalidateIntrinsicContentSize()
        }
        insertBlockView(afterView, at: index + 1, in: col)

        // The collapsed section holding the lifted text slots in between.
        var block = Block(kind: .section)
        block.collapsed = true
        let sv = makeSectionView(from: block)
        insertBlockView(sv, at: index + 1, in: col)
        sv.setBody(selected)
        sv.focusTitle()
        saveDebounced()
    }

    // MARK: drag a section by its title

    /// Where a dragged section will land: the target column, the insertion
    /// index among that column's blocks (counted with the dragged section
    /// already lifted out), an optional mid-paragraph split, and the y of the
    /// marker line in the column stack's coordinates.
    private struct SectionDrop {
        let column: NoteColumn
        let index: Int
        let split: (tv: GrowingTextView, at: Int)?
        let markerY: CGFloat
    }

    /// The fold-move gesture, started either by a drag off a selected title or
    /// by grabbing a collapsed fold anywhere. The fold dims in place, a
    /// snapshot of it follows the cursor — in its own little window, so it can
    /// be carried onto a different note — and a line shows where it will land
    /// until the button lifts. Escape cancels and leaves it put.
    private func dragSection(_ section: SectionView) {
        guard column(containing: section) != nil else { return }
        window.makeFirstResponder(nil)          // commit the title edit first

        // Everything is tracked in screen coordinates: the drag can leave this
        // window entirely, so this window's coordinate space isn't enough.
        let startScreen = NSEvent.mouseLocation
        let onScreen = window.convertToScreen(section.convert(section.bounds, to: nil))
        let grab = NSPoint(x: startScreen.x - onScreen.minX, y: startScreen.y - onScreen.minY)
        let ghost = makeGhostWindow(for: section)
        section.alphaValue = Style.dragSourceAlpha

        var drop: SectionDrop?                  // where it lands in this note…
        var foreign: NoteController?            // …or the other note it's over
        var cancelled = false
        var dragging = true
        while dragging {
            let e = NSApp.nextEvent(matching: [.leftMouseUp, .leftMouseDragged, .keyDown],
                                    until: Date().addingTimeInterval(0.02),
                                    inMode: .eventTracking, dequeue: true)
            switch e?.type {
            case .leftMouseUp: dragging = false
            case .keyDown:     if e?.keyCode == 53 { cancelled = true; dragging = false }
            default:           break
            }
            // Poll the pointer rather than read it off the event, so a mouse
            // held still at a column's edge keeps auto-scrolling.
            let screen = NSEvent.mouseLocation
            ghost?.setFrameOrigin(NSPoint(x: screen.x - grab.x, y: screen.y - grab.y))
            let over = manager?.note(at: screen)
            if let over, over !== self {
                // Over another note: that note draws the marker, ours clears.
                if foreign !== over { foreign?.clearDropPreview() }
                showDropMarker(nil)
                drop = nil
                foreign = over.previewDrop(at: screen) ? over : nil
            } else {
                foreign?.clearDropPreview()
                foreign = nil
                let p = window.convertPoint(fromScreen: screen)
                drop = dropTarget(excluding: section, at: p)
                if let drop { autoScroll(drop.column, at: p) }
                showDropMarker(drop)
            }
        }

        ghost?.orderOut(nil)
        showDropMarker(nil)
        section.alphaValue = 1
        if cancelled {
            foreign?.clearDropPreview()
        } else if let foreign {
            handOff(section, to: foreign)
        } else if let drop {
            move(section, to: drop)
        }
        foreign?.clearDropPreview()
        if section.window != nil { section.focusTitle() }
    }

    /// Hand a fold over to another note: it comes out of this one and is
    /// rebuilt there at the spot that note is previewing. Each note keeps its
    /// own undo step, since each has its own window and its own undo stack.
    private func handOff(_ section: SectionView, to other: NoteController) {
        guard let from = column(containing: section) else { return }
        let block = section.asBlock()
        let before = snapshotColumns()
        if let at = activeText, section.owns(at) { activeText = nil }
        if activeTitleSection === section { activeTitleSection = nil }
        detachBlockView(section, from: from)
        ensureNonEmpty(from)
        window.undoManager?.registerUndo(withTarget: self) { me in me.restoreBlocks(before) }
        window.undoManager?.setActionName("Move Section")
        saveDebounced()
        other.acceptDroppedSection(block)
    }

    /// A fold from another note is hovering over this one: show where it would
    /// land, and remember that spot for the drop. False means nowhere sensible.
    private func previewDrop(at screenPoint: NSPoint) -> Bool {
        let p = window.convertPoint(fromScreen: screenPoint)
        guard let drop = dropTarget(excluding: nil, at: p) else {
            clearDropPreview()
            return false
        }
        autoScroll(drop.column, at: p)
        showDropMarker(drop)
        pendingDrop = drop
        return true
    }

    private func clearDropPreview() {
        showDropMarker(nil)
        pendingDrop = nil
    }

    /// Take in a fold dragged over from another note, at the previewed spot.
    private func acceptDroppedSection(_ block: Block) {
        guard let drop = pendingDrop else { return }
        clearDropPreview()
        let before = snapshotColumns()
        let section = makeSectionView(from: block)
        land(section, at: drop)
        window.undoManager?.registerUndo(withTarget: self) { me in me.restoreBlocks(before) }
        window.undoManager?.setActionName("Move Section")
        saveDebounced()
        focus()
        section.focusTitle()
    }

    /// The snapshot of the fold that floats under the cursor mid-drag. It's its
    /// own borderless window rather than a subview, so the fold can be carried
    /// clear of this note and dropped on another one.
    private func makeGhostWindow(for section: SectionView) -> NSWindow? {
        let bounds = section.bounds
        guard bounds.width > 1, bounds.height > 1,
              let rep = section.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        section.cacheDisplay(in: bounds, to: rep)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        let w = NSWindow(contentRect: window.convertToScreen(section.convert(bounds, to: nil)),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .floating
        w.alphaValue = Style.dragGhostAlpha
        w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        w.hasShadow = true
        let iv = NSImageView(frame: NSRect(origin: .zero, size: bounds.size))
        iv.image = image
        w.contentView = iv
        w.orderFront(nil)
        return w
    }


    /// The landing spot for a dragged fold given a pointer in window
    /// coordinates. `section` is the fold being moved when it started in this
    /// note (it doesn't count toward the indices, since it's about to be lifted
    /// out) and nil when it's arriving from another note.
    private func dropTarget(excluding section: SectionView?, at windowPoint: NSPoint) -> SectionDrop? {
        guard let col = dropColumn(at: windowPoint) else { return nil }
        let stack = col.stack
        let p = stack.convert(windowPoint, from: nil)
        let gap = stack.spacing / 2
        // The column as it will be once the dragged section is lifted out —
        // the indices here are the ones the reinsertion uses.
        let blocks = stack.arrangedSubviews.filter { $0 !== section }
        guard let first = blocks.first, let last = blocks.last else {
            return SectionDrop(column: col, index: 0, split: nil, markerY: 0)
        }
        if p.y <= first.frame.minY {
            return SectionDrop(column: col, index: 0, split: nil, markerY: first.frame.minY - gap)
        }
        guard let i = blocks.firstIndex(where: { p.y < $0.frame.maxY }) else {
            return SectionDrop(column: col, index: blocks.count, split: nil,
                               markerY: last.frame.maxY + gap)
        }
        let block = blocks[i]
        if p.y < block.frame.minY {              // in the gap above this block
            return SectionDrop(column: col, index: i, split: nil,
                               markerY: block.frame.minY - gap)
        }
        // Over a text block: land on the nearest line boundary and split the
        // paragraph there, so a fold can drop into the middle of prose instead
        // of only above or below the whole run of text.
        if let tv = block as? GrowingTextView, !tv.isHidden,
           let cut = lineBoundary(in: tv, at: tv.convert(windowPoint, from: nil)) {
            let markerY = stack.convert(NSPoint(x: 0, y: cut.y), from: tv).y
            if cut.index <= 0 {
                return SectionDrop(column: col, index: i, split: nil, markerY: markerY)
            }
            if cut.index >= (tv.string as NSString).length {
                return SectionDrop(column: col, index: i + 1, split: nil, markerY: markerY)
            }
            return SectionDrop(column: col, index: i + 1, split: (tv, cut.index), markerY: markerY)
        }
        // Over another section (or an empty text block): above or below it,
        // whichever half the pointer is in.
        let below = p.y > block.frame.midY
        return SectionDrop(column: col, index: below ? i + 1 : i, split: nil,
                           markerY: below ? block.frame.maxY + gap : block.frame.minY - gap)
    }

    /// The column under the pointer, or the nearest one when it strays outside
    /// — a drag off the side still has somewhere sensible to land.
    private func dropColumn(at windowPoint: NSPoint) -> NoteColumn? {
        let p = columnsHost.convert(windowPoint, from: nil)
        return columns.first { $0.view.frame.minX <= p.x && p.x <= $0.view.frame.maxX }
            ?? columns.min { abs($0.view.frame.midX - p.x) < abs($1.view.frame.midX - p.x) }
    }

    /// The line boundary in `tv` nearest `point` (in the text view's own
    /// coordinates): the character index to split at and the y to draw the
    /// marker at. Nil for an empty block, which has no lines to aim between.
    private func lineBoundary(in tv: GrowingTextView, at point: NSPoint) -> (index: Int, y: CGFloat)? {
        guard let lm = tv.layoutManager, let tc = tv.textContainer,
              (tv.string as NSString).length > 0 else { return nil }
        lm.ensureLayout(for: tc)
        guard lm.numberOfGlyphs > 0 else { return nil }
        let origin = tv.textContainerOrigin
        let p = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        var glyphs = NSRange()
        let frag = lm.lineFragmentRect(forGlyphAt: lm.glyphIndex(for: p, in: tc),
                                       effectiveRange: &glyphs)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let below = p.y > frag.midY
        return (below ? NSMaxRange(chars) : chars.location,
                (below ? frag.maxY : frag.minY) + origin.y)
    }

    /// Draw (or clear, with nil) the line marking the drop. It lives in the
    /// column's stack so it scrolls and clips with the content.
    private func showDropMarker(_ drop: SectionDrop?) {
        guard let drop else {
            dropMarker?.removeFromSuperview()
            return
        }
        let marker = dropMarker ?? {
            let v = NSView()
            v.wantsLayer = true
            v.layer?.backgroundColor = Style.dropMarkerColor.cgColor
            v.layer?.cornerRadius = 1
            return v
        }()
        if marker.superview !== drop.column.stack {
            marker.removeFromSuperview()
            drop.column.stack.addSubview(marker)
        }
        marker.frame = NSRect(x: 0, y: drop.markerY - 1,
                              width: drop.column.stack.bounds.width, height: 2)
        dropMarker = marker
    }

    /// Nudge a column while the drag hugs its top or bottom edge, so a section
    /// can be dropped somewhere that's currently scrolled out of sight.
    private func autoScroll(_ col: NoteColumn, at windowPoint: NSPoint) {
        let clip = col.scroll.contentView
        let p = clip.convert(windowPoint, from: nil)
        let vis = clip.bounds
        let edge: CGFloat = 26, step: CGFloat = 8
        var dy: CGFloat = 0
        if p.y < vis.minY + edge { dy = -step }         // the clip is flipped: minY is the top
        else if p.y > vis.maxY - edge { dy = step }
        guard dy != 0 else { return }
        let limit = max(col.stack.frame.height - vis.height, 0)
        let y = min(max(vis.origin.y + dy, 0), limit)
        guard y != vis.origin.y else { return }
        clip.scroll(to: NSPoint(x: vis.origin.x, y: y))
        col.scroll.reflectScrolledClipView(clip)
    }

    /// Land the dragged section: lift it out of its column and put it back at
    /// the target index — splitting a paragraph in two when the drop landed
    /// mid-text, with the tail moving below the fold. One undo step restores
    /// the whole block layout, split and all.
    private func move(_ section: SectionView, to drop: SectionDrop) {
        guard let from = column(containing: section) else { return }
        let before = snapshotColumns()
        detachBlockView(section, from: from)
        land(section, at: drop)
        ensureNonEmpty(from)
        window.undoManager?.registerUndo(withTarget: self) { me in me.restoreBlocks(before) }
        window.undoManager?.setActionName("Move Section")
        saveDebounced()
    }

    /// Put an already-built fold down at `drop`: splitting a paragraph in two
    /// when the drop landed mid-text (the tail moves below the fold), and
    /// giving it somewhere to type when it lands at the very bottom. Shared by
    /// a move inside one note and a hand-off between two.
    private func land(_ section: SectionView, at drop: SectionDrop) {
        let target = drop.column
        var index = min(drop.index, target.stack.arrangedSubviews.count)
        if let split = drop.split, let ts = split.tv.textStorage {
            let tailRange = NSRange(location: split.at, length: max(ts.length - split.at, 0))
            let tail = ts.attributedSubstring(from: tailRange)
            if tailRange.length > 0 {
                ts.deleteCharacters(in: tailRange)
                split.tv.invalidateIntrinsicContentSize()
            }
            let tailView = GrowingTextView.make(delegate: self, fontSize: fontSize)
            if tail.length > 0 {
                tailView.textStorage?.setAttributedString(tail)
                tailView.invalidateIntrinsicContentSize()
            }
            insertBlockView(tailView, at: index, in: target)   // the section slots in above it
            index = min(index, target.stack.arrangedSubviews.count)
        }
        insertBlockView(section, at: index, in: target)
        // A fold left sitting at the very bottom leaves nowhere to type — give
        // it the same trailing text block a freshly inserted section gets.
        if target.stack.arrangedSubviews.last === section {
            appendBlockView(makeTextView(from: Block(kind: .text)), in: target)
        }
    }

    /// Pull a block view out of its column, dropping the width constraint that
    /// pinned it to that column's stack — it gets a fresh one on reinsertion,
    /// and a stale one would reference another column's stack after a move.
    private func detachBlockView(_ v: NSView, from col: NoteColumn) {
        for c in col.stack.constraints
        where c.firstAttribute == .width && c.secondAttribute == .width
            && ((c.firstItem === v && c.secondItem === col.stack)
                || (c.firstItem === col.stack && c.secondItem === v)) {
            c.isActive = false
        }
        col.stack.removeArrangedSubview(v)
        v.removeFromSuperview()
    }

    /// Rebuild every column from a block snapshot — the undo (and redo) of a
    /// section move, which can reorder and split blocks in one gesture.
    private func restoreBlocks(_ cols: [[Block]]) {
        guard cols.count == columns.count else { return }
        let before = snapshotColumns()
        activeText = nil
        activeTitleSection = nil
        for (i, col) in columns.enumerated() {
            for v in Array(col.stack.arrangedSubviews) { detachBlockView(v, from: col) }
            for block in cols[i] {
                switch block.kind {
                case .text:    appendBlockView(makeTextView(from: block), in: col)
                case .section: appendBlockView(makeSectionView(from: block), in: col)
                }
            }
            ensureNonEmpty(col)
        }
        window.undoManager?.registerUndo(withTarget: self) { me in me.restoreBlocks(before) }
        window.undoManager?.setActionName("Move Section")
        saveDebounced()
    }

    /// A borderless text button styled like the existing subtle "✕".
    private func chromeButton(_ title: String, size: CGFloat, fontSize: CGFloat) -> NSButton {
        let b = bareButton(frame: NSRect(x: 0, y: 0, width: size, height: size))
        b.title = title
        b.font = NSFont.systemFont(ofSize: fontSize)
        b.contentTintColor = Style.chromeColor
        return b
    }

    /// A borderless SF Symbol button targeting this controller.
    private func symbolButton(_ symbol: String, point: CGFloat, action: Selector) -> NSButton {
        chromeSymbolButton(symbol, point: point, target: self, action: action)
    }

    /// A 12pt circular tray button - the shared chassis for the hollow ink
    /// ring and the colored swatch dots (they differ only in fill and border).
    private func inkButton(at origin: NSPoint, action: Selector) -> NSButton {
        let b = bareButton(frame: NSRect(origin: origin, size: NSSize(width: 12, height: 12)),
                           target: self, action: action)
        b.wantsLayer = true
        b.layer?.cornerRadius = 6
        b.autoresizingMask = [.maxXMargin, .minYMargin]
        return b
    }

    // MARK: state → NoteData
    private func snapshot() -> NoteData {
        let f = window.frame
        // A single column saves as plain `blocks` — the same shape as before
        // conjoining existed, so old files round-trip and a note that drops
        // back to one column becomes a normal note file again automatically.
        let cols = columns.map { col in blockViews(in: col).map { $0.asBlock() } }
        return NoteData(id: id, text: currentSummary(), fontSize: fontSize,
                        frame: [f.origin.x, f.origin.y, f.size.width, f.size.height],
                        blocks: cols.count == 1 ? cols[0] : nil,
                        columns: cols.count == 1 ? nil : cols,
                        columnWeights: cols.count == 1 ? nil : colWeights,
                        space: Spaces.uuid(of: window))
    }

    private func applyTint(focused: Bool) {
        let tint = focused ? Style.focusedTint : Style.idleTint
        if #available(macOS 26.0, *), let g = glass as? NSGlassEffectView {
            g.tintColor = tint
        } else {
            fallbackTint?.layer?.backgroundColor = tint.cgColor
        }
    }

    // MARK: toolbar actions & ink
    @objc private func newNote() { manager?.newNote(beside: self) }
    @objc private func startMeeting() { manager?.startMeeting() }

    private func changeFont(by delta: CGFloat) {
        // Cursor in a section title → step that header's font instead.
        if let s = activeTitleSection { changeTitleFont(of: s, by: delta); return }
        setFont(size: fontSize + delta)
    }

    /// Make `size` (clamped to the scale) the font at the cursor / selection —
    /// the stepper and the size menu both land here.
    private func setFont(size: CGFloat) {
        if let s = activeTitleSection { setTitleFont(of: s, size: size); return }
        let newSize = min(max(size, Style.minFont), Style.maxFont)
        guard newSize != fontSize else { return }
        fontSize = newSize
        sizeLabel.stringValue = "\(Style.sizeRank(newSize))"
        currentFont = Style.noteFont(newSize)

        guard let tv = activeText ?? firstTextView() else { saveDebounced(); return }
        let range = tv.selectedRange()
        if range.length > 0 {
            // resize just the highlighted text in the active block
            tv.textStorage?.addAttribute(.font, value: currentFont, range: range)
            // Attribute edits skip didChangeText, so re-measure the block here
            // or the taller text paints over everything stacked below it.
            tv.invalidateIntrinsicContentSize()
        }
        // and make whatever you type next use this size (the "cursor" case)
        tv.typingAttributes[.font] = currentFont
        saveDebounced()
    }

    /// Step a section header's font size, mirroring it in the readout.
    private func changeTitleFont(of section: SectionView, by delta: CGFloat) {
        setTitleFont(of: section, size: section.titleFontSize + delta)
    }

    private func setTitleFont(of section: SectionView, size: CGFloat) {
        let newSize = min(max(size, Style.minFont), Style.maxFont)
        guard newSize != section.titleFontSize else { return }
        section.setTitleFontSize(newSize)
        sizeLabel.stringValue = "\(Style.sizeRank(newSize))"
        saveDebounced()
    }

    /// A double-tap fired inside a section header: ink triggers color the
    /// whole title (WW back to white), ## starts a fresh section right below.
    private func runTitleShortcut(_ ch: Character, in section: SectionView) {
        if ch == "#" {
            insertSection(after: section)   // saves via insertFreshSection
        } else {
            section.setTitleInk(name: Style.ink(for: ch)?.name)
            saveDebounced()
        }
    }

    /// Slide the swatch dots out from behind the ring, or tuck them back under.
    // MARK: note drawer

    @objc private func toggleDrawer() { setDrawer(open: !drawerOpen) }

    /// Rebuild the drawer's rows from the manager's ordered list (cheap: the
    /// store decodes only id + first line per note).
    func refreshDrawer() {
        guard drawer != nil, drawerOpen, let m = manager else { return }
        drawer.reload(entries: m.drawerEntries(), currentID: id)
    }

    /// Body frame for the current drawer state (open pushes it right).
    private func bodyFrame(open: Bool) -> NSRect {
        let cw = container.bounds.width
        let x = open ? drawerWidth + Style.drawerGap : Style.padding
        return NSRect(x: x, y: columnsHost.frame.minY,
                      width: cw - x - Style.padding, height: columnsHost.frame.height)
    }

    /// Where the handle sits: in the note's left padding while the drawer is
    /// closed, centered in the gap just outside the drawer's edge while open.
    private func tabX(open: Bool) -> CGFloat {
        open ? drawerWidth + (Style.drawerGap - drawerTab.frame.width) / 2 : 2
    }

    /// Drag on the handle or the drawer's edge: widen/narrow, live, keeping
    /// the body at least a column wide.
    private func resizeDrawer(by dx: CGFloat) {
        let maxW = container.bounds.width - Style.minColumnWidth - Style.drawerGap - Style.padding
        let w = max(Style.drawerMinWidth, min(maxW, drawerWidth + dx))
        guard w != drawerWidth else { return }
        drawerWidth = w
        drawer.frame = NSRect(x: 0, y: drawer.frame.minY, width: w, height: drawer.frame.height)
        drawerTab.setFrameOrigin(NSPoint(x: tabX(open: true), y: drawerTab.frame.minY))
        columnsHost.frame = bodyFrame(open: true)
    }

    /// One width for every note - the drawer is the same list everywhere.
    private func saveDrawerWidth() {
        UserDefaults.standard.set(Double(drawerWidth), forKey: Self.drawerWidthKey)
    }

    /// Slide the drawer in from the left edge (pushing the body right) or back
    /// out. The handle rides the drawer's edge so it's always where you left it.
    private func setDrawer(open: Bool) {
        guard open != drawerOpen else { return }
        drawerOpen = open
        if open {
            refreshDrawer()
            drawer.isHidden = true
            drawer.isHidden = false
            let mon = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                guard let self, ev.keyCode == 53, ev.window === self.window else { return ev }
                self.setDrawer(open: false)
                return nil
            }
            drawerEscMonitor = mon
        } else if let mon = drawerEscMonitor {
            NSEvent.removeMonitor(mon)
            drawerEscMonitor = nil
        }
        let body = bodyFrame(open: open)
        let drawerX: CGFloat = open ? 0 : -drawerWidth
        let handleX = tabX(open: open)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            drawer.animator().setFrameOrigin(NSPoint(x: drawerX, y: drawer.frame.minY))
            drawerTab.animator().setFrameOrigin(NSPoint(x: handleX, y: drawerTab.frame.minY))
            columnsHost.animator().frame = body
        }, completionHandler: { [weak self] in
            guard let self, !self.drawerOpen else { return }
            self.drawer.isHidden = true
        })
        drawerTab.toolTip = open ? "Hide the note list (Cmd+S)" : "Show all notes (Cmd+S)"
    }

    /// Show the strip while the pointer is on it or one of its menus hangs
    /// open, so sliding down into the size menu doesn't fade the bar away.
    private func updateStripFade() {
        guard let strip else { return }
        let show = pointerOnStrip || inkTrayExpanded || sizeMenuOpen
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            strip.animator().alphaValue = show ? 1 : 0
        }
    }

    /// Drop the swatch column out of the strip, or tuck it back up.
    private func setInkTray(expanded: Bool) {
        guard expanded != inkTrayExpanded else { return }
        inkTrayExpanded = expanded
        inkTab.isOpen = expanded
        setPanel(inkPanel, shown: expanded)
    }

    /// Where a hanging panel rests: body top on the tab's bottom edge. The
    /// panel itself is taller (it covers the tab); `bodyHeight` is the dropdown.
    private func panelRest(_ panel: HangingPanel) -> NSPoint {
        NSPoint(x: panel.frame.minX,
                y: container.bounds.height - Style.stripHeight - panel.bodyHeight + Style.panelAttach + Style.panelTuck)
    }

    /// Fade a hanging panel in with a short drop, or back out (hidden once
    /// gone so an invisible panel can't eat clicks). Reopening mid-close is
    /// safe: the animator sets the model alpha to 1 at once, so the earlier
    /// close's completion sees it and leaves the panel showing.
    private func setPanel(_ panel: HangingPanel, shown: Bool) {
        let rest = panelRest(panel)
        if shown {
            panel.isHidden = false
            panel.setFrameOrigin(rest)
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            ctx.allowsImplicitAnimation = true
            panel.animator().alphaValue = shown ? 1 : 0
        }, completionHandler: { [weak panel] in
            guard let panel, panel.alphaValue == 0 else { return }
            panel.isHidden = true
        })
    }

    // MARK: size menu

    /// Build the menu once: every rank on the scale, one row each, in a
    /// column that shows `sizeMenuVisible` ranks and scrolls the rest.
    private func makeSizeMenu() -> HangingPanel {
        let ranks = Int(Style.maxFont - Style.minFont) + 1
        let full = CGFloat(ranks) * Style.sizeRowHeight + 12
        let capped = CGFloat(Style.sizeMenuVisible) * Style.sizeRowHeight + 12
        let avail = container.bounds.height - Style.stripHeight - Style.cornerRadius
        let h = min(full, capped, avail)
        let panel = HangingPanel(frame: NSRect(x: sizeButton.frame.minX,
                                               y: container.bounds.height - Style.stripHeight - h + Style.panelAttach + Style.panelTuck,
                                               width: Style.sizeMenuWidth, height: h))
        panel.autoresizingMask = [.maxXMargin, .minYMargin]
        panel.isHidden = true
        panel.alphaValue = 0

        let rowW = Style.sizeMenuWidth - 8
        let scroll = NSScrollView(frame: NSRect(x: 4, y: 6, width: rowW, height: h - 12))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .allowed
        scroll.autoresizingMask = [.width, .height]
        let stack = FlippedStack()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = stack
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            stack.topAnchor.constraint(equalTo: clip.topAnchor),
            stack.widthAnchor.constraint(equalTo: clip.widthAnchor),
        ])
        sizeRows = (1...ranks).map { rank in
            let r = SizeRow(rank: rank, width: rowW)
            r.translatesAutoresizingMaskIntoConstraints = false
            r.heightAnchor.constraint(equalToConstant: Style.sizeRowHeight).isActive = true
            r.onTap = { [weak self] in
                guard let self else { return }
                self.setFont(size: Style.minFont + CGFloat(rank - 1))
                for row in self.sizeRows { row.isCurrent = row.rank == rank }
            }
            return r
        }
        sizeRows.forEach { stack.addArrangedSubview($0) }
        for r in sizeRows { r.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        panel.content.addSubview(scroll)
        sizeScroll = scroll

        let hover = SizeListTracker(frame: scroll.frame)
        hover.autoresizingMask = [.width, .height]
        hover.rows = sizeRows
        hover.attach(to: scroll)
        panel.content.addSubview(hover)

        // When the list is taller than the column, fade its bottom so the
        // cut-off row reads as "more below" rather than a mistake.
        if full > h {
            // A HoverZone so the fade is click-through: the rows under it
            // still take the tap.
            let fade = HoverZone(frame: NSRect(x: 0, y: 0, width: Style.sizeMenuWidth, height: 22))
            fade.wantsLayer = true
            let g = CAGradientLayer()
            g.frame = fade.bounds
            g.colors = [NSColor(calibratedWhite: 0.12, alpha: 0.85).cgColor, NSColor.clear.cgColor]
            g.startPoint = CGPoint(x: 0.5, y: 0)   // layers aren't flipped: 0 = bottom
            g.endPoint = CGPoint(x: 0.5, y: 1)
            fade.layer?.addSublayer(g)
            panel.content.addSubview(fade)
        }
        container.addSubview(panel, positioned: .below, relativeTo: strip)
        sizeZone.frame = NSRect(x: panel.frame.minX - 6,
                                y: panel.frame.minY - 4,
                                width: panel.frame.width + 12,
                                height: container.bounds.height - (panel.frame.minY - 4))
        container.addSubview(sizeZone, positioned: .below, relativeTo: strip)
        return panel
    }

    private func setSizeMenu(open: Bool) {
        guard open != sizeMenuOpen else { return }
        sizeMenuOpen = open
        sizeButton.isOpen = open
        if open {
            // Rebuild if the note shrank under the 10-row cap (or grew back).
            let ranks = Int(Style.maxFont - Style.minFont) + 1
            let want = min(CGFloat(ranks) * Style.sizeRowHeight + 12,
                           CGFloat(Style.sizeMenuVisible) * Style.sizeRowHeight + 12,
                           container.bounds.height - Style.stripHeight - Style.cornerRadius)
            if let m = sizeMenu, m.bodyHeight != want {
                m.removeFromSuperview()
                sizeMenu = nil
            }
            let menu = sizeMenu ?? makeSizeMenu()
            sizeMenu = menu
            let current = Int(sizeLabel.stringValue) ?? Style.sizeRank(fontSize)
            for r in sizeRows { r.isCurrent = r.rank == current }
            if let scroll = sizeScroll, let row = sizeRows.first(where: { $0.rank == current }) {
                scroll.layoutSubtreeIfNeeded()
                let visible = scroll.contentView.bounds.height
                let docH = scroll.documentView?.frame.height ?? 0
                let y = max(0, min(docH - visible, row.frame.midY - visible / 2))
                scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            setPanel(menu, shown: true)
            sizeMenuMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
                guard let self, self.sizeMenuOpen,
                      ev.keyCode == 53, ev.window === self.window else { return ev }
                self.setSizeMenu(open: false)
                return nil
            }
        } else {
            if let m = sizeMenu { setPanel(m, shown: false) }
            if let mon = sizeMenuMonitor {
                NSEvent.removeMonitor(mon)
                sizeMenuMonitor = nil
            }
        }
    }

    /// Ring click: back to the default white ink (recolors any selection too).
    /// While a section title is being edited, it clears that title's ink.
    @objc private func inkRingTapped() {
        if let s = activeTitleSection {
            s.setTitleInk(name: nil)
            saveDebounced()
            return
        }
        applyInk(nil)
    }

    /// Swatch click: switch to that ink and recolor any selected text. While a
    /// section title is being edited, it colors that title instead.
    @objc private func inkTapped(_ sender: NSButton) {
        if let s = activeTitleSection {
            s.setTitleInk(name: Style.inks[sender.tag].name)
            saveDebounced()
            return
        }
        applyInk(Style.inks[sender.tag].color)
    }

    /// Make `color` (nil = default white) the active ink: recolor the current
    /// selection, aim the typing attributes so the next character uses it, and
    /// refresh the ring/swatch chrome. Wrapped in shouldChangeText/didChangeText
    /// so recoloring a selection is undoable.
    private func applyInk(_ color: NSColor?) {
        adoptingInkSuppressed = true
        defer { adoptingInkSuppressed = false }
        ink = color
        refreshInkChrome()
        let target = ink ?? Style.textColor
        if let tv = activeText ?? firstTextView() {
            let range = tv.selectedRange()
            if range.length > 0, tv.shouldChangeText(in: range, replacementString: nil) {
                tv.textStorage?.addAttribute(.foregroundColor, value: target, range: range)
                tv.didChangeText()
            }
            tv.typingAttributes[.foregroundColor] = target
            window.makeFirstResponder(tv)
        }
        saveDebounced()
    }

    /// Repaint the swatch tray and ring to reflect the active ink.
    private func refreshInkChrome() {
        for (i, b) in inkButtons.enumerated() {
            let active = ink == Style.inks[i].color
            b.layer?.borderWidth = active ? 2 : 1
            b.layer?.borderColor = NSColor(calibratedWhite: 1,
                                           alpha: active ? 0.95 : 0.35).cgColor
        }
        inkRing.layer?.backgroundColor = (ink ?? .clear).cgColor
    }

    /// Follow the cursor's color (Google Docs style): landing in colored text
    /// makes that color the active ink, so typing continues in it and the
    /// swatch tray tracks along. The text itself is never touched. Colors are
    /// matched loosely because RTF round-trips can hand them back in a
    /// different colorspace than the swatch constants.
    private func adoptInk(at color: NSColor?) {
        let next = Style.inks.first { sameColor($0.color, color) }?.color
        guard next != ink else { return }
        ink = next
        refreshInkChrome()
    }

    private func sameColor(_ a: NSColor, _ b: NSColor?) -> Bool {
        guard let a = a.usingColorSpace(.sRGB),
              let b = b?.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.02
            && abs(a.greenComponent - b.greenComponent) < 0.02
            && abs(a.blueComponent - b.blueComponent) < 0.02
    }

    @objc private func closeNote() { window.close() }

    /// Cmd+W. A borderless window has no close button, so the stock
    /// performClose: only beeps. Close the same way the ✕ button does.
    /// Key-repeat is ignored so holding the keys can't walk through every note.
    @objc func closeFromMenu(_ sender: Any?) {
        if let e = NSApp.currentEvent, e.type == .keyDown, e.isARepeat { return }
        window.close()
    }

    /// Cmd+D. Delete this note, behind the same confirm dialog as the
    /// sidebar's trash button. Key-repeat ignored so it can't stack dialogs.
    @objc func deleteFromMenu(_ sender: Any?) {
        if let e = NSApp.currentEvent, e.type == .keyDown, e.isARepeat { return }
        manager?.confirmDelete(id: id, title: displayTitle)
    }

    /// Cmd+S. The left-edge note list. Checkmark tracks whether it's open.
    @objc func toggleSidebar(_ sender: Any?) {
        if let e = NSApp.currentEvent, e.type == .keyDown, e.isARepeat { return }
        setDrawer(open: !drawerOpen)
    }

    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleSidebar(_:)) {
            menuItem.title = drawerOpen ? "Hide Sidebar" : "Show Sidebar"
            menuItem.state = drawerOpen ? .on : .off
        }
        return true
    }

    /// True when nothing has been typed in any block (no text, no section title).
    /// Equivalent to "no block contributes a summary line."
    var isEmpty: Bool { currentSummary().isEmpty }

    /// Live title for the switcher — reflects unsaved typing, not just disk.
    var displayTitle: String { NoteData.title(from: currentSummary()) }

    /// Bring this note's window forward and give it the keyboard.
    func focus() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let tv = activeText ?? firstTextView() { window.makeFirstResponder(tv) }
    }

    // MARK: text delegate (typing shortcuts, auto-cap, ink)
    func textDidChange(_ notification: Notification) {
        if let tv = notification.object as? NSTextView {
            activeText = tv
            noteUndoneCap(in: tv)
        }
        saveDebounced()
    }

    /// Force every edit to use the chosen size and ink. AppKit resets the text
    /// view's typing attributes to the surrounding text after each keystroke,
    /// which is what made a bumped-up size silently fall back — this defeats
    /// that. The active ink itself follows the cursor (adoptInk), so "ink"
    /// here is already whatever color the caret is sitting in.
    func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange,
                  replacementString: String?) -> Bool {
        if applyingCaseFix { return true }
        textView.typingAttributes[.font] = currentFont
        textView.typingAttributes[.foregroundColor] = ink ?? Style.textColor
        // The rule's newline carries the short line metrics. A character typed
        // on the next line has to start a normal paragraph, or that line
        // comes out 8pt tall.
        if affectedCharRange.length == 0, affectedCharRange.location > 0,
           let storage = textView.textStorage, storage.length > 0 {
            let s = storage.string as NSString
            let prevAt = min(affectedCharRange.location, s.length) - 1
            let prevPara = s.paragraphRange(for: NSRange(location: prevAt, length: 0))
            if Rule.isMarkerLine(s.substring(with: prevPara)),
               affectedCharRange.location == NSMaxRange(prevPara) {
                textView.typingAttributes[.paragraphStyle] = NSParagraphStyle.default
            }
        }

        // A keystroke aimed at the rule itself lands on the next line. The
        // line is one object; typing into it would split the marker.
        if let s = replacementString, !s.isEmpty, affectedCharRange.length == 0,
           !textView.hasMarkedText(), redirectTypingOffRule(s, at: affectedCharRange.location, in: textView) {
            return false
        }

        // Double-tap shortcuts: type the same trigger twice in a row (RR, GG,
        // BB, WW, ##) and both characters vanish, replaced by the action. The
        // location check means only back-to-back keystrokes count — a trigger
        // typed next to a pre-existing copy of itself doesn't fire.
        if let s = replacementString, s.count == 1, let ch = s.first,
           Style.shortcutTriggers.contains(ch) {
            if let p = pendingShortcut, p.char == ch,
               p.tv == ObjectIdentifier(textView),
               affectedCharRange.location == p.location + 1 {
                pendingShortcut = nil
                consumeShortcut(ch, in: textView, firstCharAt: p.location,
                                restoring: p.replaced)
                return false                    // swallow the second character
            }
            let replaced = affectedCharRange.length > 0
                ? textView.textStorage?.attributedSubstring(from: affectedCharRange)
                : nil
            pendingShortcut = (ch, affectedCharRange.location,
                               ObjectIdentifier(textView), replaced)
        } else if replacementString?.isEmpty == false {
            pendingShortcut = nil               // any other typing breaks the pair
        }

        // "- " or "* " at the start of a line → a bullet. The dash is already
        // in the text; swap it for the bullet prefix and swallow the space.
        if replacementString == " ", affectedCharRange.length == 0,
           !textView.hasMarkedText(), startsBulletTrigger(at: affectedCharRange.location, in: textView) {
            let para = paragraphRange(in: textView, at: affectedCharRange.location)
            setBullet(level: 0, on: para, in: textView)
            return false
        }

        // "[] " or "[ ] " at the start of a line → a checklist box. Same
        // dance: the brackets are already in the text; swap them for the
        // box prefix and swallow the space.
        if replacementString == " ", affectedCharRange.length == 0,
           !textView.hasMarkedText(), startsChecklistTrigger(at: affectedCharRange.location, in: textView) {
            let para = paragraphRange(in: textView, at: affectedCharRange.location)
            setChecklist(done: false, on: para, in: textView)
            return false
        }

        // "--- " → a horizontal rule, caret on the line below.
        if replacementString == " ", affectedCharRange.length == 0,
           spaceOnRuleTrigger(at: affectedCharRange.location, in: textView) {
            return false
        }

        // Sentence capitals go in once the word is finished (space or
        // punctuation after it), the way Google Docs does it — never while
        // the letter is being typed. Return is handled in doCommandBy, since
        // the bullet/checklist handlers eat it first.
        if let t = replacementString?.first, replacementString?.count == 1,
           sentenceTerminators.contains(t), affectedCharRange.length == 0 {
            scheduleSentenceCap(wordEndingAt: affectedCharRange.location, in: textView)
        }
        return true
    }

    /// Sentence auto-capitalization, the Google Docs way: nothing happens
    /// while a word is being typed; once it is finished the first letter of a
    /// word that starts a sentence is uppercased, and a lone "i" becomes "I".
    /// The capital goes in right before the terminator, in the same
    /// keystroke, so ⌘Z behaves like any other typing undo. A word whose
    /// capital was undone or edited back to lowercase is remembered and left
    /// alone. Plain string logic, nothing platform-specific, on purpose:
    /// this has to port with the rest of the editor.
    private func scheduleSentenceCap(wordEndingAt location: Int, in tv: NSTextView) {
        guard !tv.hasMarkedText(), let ts = tv.textStorage,
              let word = sentenceWord(endingAt: location, in: tv) else { return }
        let tvID = ObjectIdentifier(tv)
        if let bp = autoCapBypass, bp.tv == tvID, bp.location == word.location { return }
        let first = NSRange(location: word.location, length: 1)
        let upper = (ts.string as NSString).substring(with: first).uppercased()
        let attrs = ts.attributes(at: first.location, effectiveRange: nil)
        let sel = tv.selectedRange()
        applyingCaseFix = true
        defer { applyingCaseFix = false }
        guard tv.shouldChangeText(in: first, replacementString: upper) else { return }
        ts.replaceCharacters(in: first, with: NSAttributedString(string: upper, attributes: attrs))
        tv.didChangeText()
        tv.setSelectedRange(sel)
        lastAutoCap = (tvID, first.location)
        autoCapBypass = nil
    }

    /// The word that ends right at `location`, when it should get a capital:
    /// it starts with a lowercase letter and either begins a sentence or is a
    /// lone "i". Nil otherwise.
    private func sentenceWord(endingAt location: Int, in tv: NSTextView) -> NSRange? {
        let s = tv.string as NSString
        guard location > 0, location <= s.length else { return nil }
        var start = location
        while start > 0, let sc = Unicode.Scalar(s.character(at: start - 1)),
              Character(sc).isLetter || Character(sc).isNumber || sc == "'" {
            start -= 1
        }
        guard start < location else { return nil }
        let range = NSRange(location: start, length: location - start)
        let word = s.substring(with: range)
        guard let first = word.first, first.isLowercase else { return nil }
        if word == "i" { return range }
        return startsSentence(at: start, in: tv) ? range : nil
    }

    /// The capital an auto-cap put in is lowercase again (⌘Z, or retyped):
    /// remember the spot so finishing that word again leaves it be.
    private func noteUndoneCap(in tv: NSTextView) {
        guard let cap = lastAutoCap, cap.tv == ObjectIdentifier(tv) else { return }
        let s = tv.string as NSString
        guard cap.location < s.length, let sc = Unicode.Scalar(s.character(at: cap.location)),
              Character(sc).isLowercase else { return }
        autoCapBypass = cap
        lastAutoCap = nil
    }

    /// Whether a character typed at `location` begins a sentence: the start
    /// of the block, right after a newline, or after . ! ? followed by
    /// whitespace. Walks back over any run of spaces first.
    private func startsSentence(at location: Int, in tv: NSTextView) -> Bool {
        let s = tv.string as NSString
        var i = location - 1
        var sawSpace = false
        while i >= 0 {
            guard let scalar = Unicode.Scalar(s.character(at: i)) else { return false }
            let char = Character(scalar)
            if char == " " || char == "\t" { sawSpace = true; i -= 1; continue }
            if char.isNewline || char == "\u{FFFC}" { return true }   // image counts as a line break
            if sawSpace, Bullets.glyphs.contains(char) || Checklist.glyphs.contains(char),
               i == paragraphRange(in: tv, at: i).location { return true }
            return sawSpace && ".!?".contains(char)
        }
        return true                             // nothing before it — block start
    }

    /// Finish a fired double-tap: swap the first trigger character (the second
    /// was never inserted) back for whatever it replaced — a selection the
    /// first tap deleted, or nothing — re-select that text, and run the
    /// action, so an ink shortcut lands on the restored selection. Deferred a
    /// tick so the text view finishes the keystroke it's mid-way through
    /// before the storage mutates under it.
    private func consumeShortcut(_ ch: Character, in tv: NSTextView, firstCharAt location: Int,
                                 restoring replaced: NSAttributedString?) {
        DispatchQueue.main.async { [weak self, weak tv] in
            guard let self, let tv else { return }
            let restored = replaced ?? NSAttributedString()
            let del = NSRange(location: location, length: 1)
            if let ts = tv.textStorage, del.upperBound <= ts.length,
               tv.shouldChangeText(in: del, replacementString: restored.string) {
                ts.replaceCharacters(in: del, with: restored)
                tv.didChangeText()
            }
            // Cursor after the restored text for ##; the text itself
            // re-selected for the ink shortcuts so the color lands on it.
            // Clamped to the storage: if the guarded restore above was skipped,
            // the unclamped range could run past the end and raise.
            let len = (tv.string as NSString).length
            if ch == "#" {
                tv.setSelectedRange(NSRange(location: min(location + restored.length, len),
                                            length: 0))
                self.insertSection()
            } else {
                let loc = min(location, len)
                tv.setSelectedRange(NSRange(location: loc,
                                            length: min(restored.length, len - loc)))
                self.applyInk(Style.ink(for: ch)?.color)
            }
        }
    }

    /// Cmd+= / Cmd+- (Edit menu) step the font size at the cursor, resizing
    /// the selection too if there is one. The window delegate sits in the
    /// responder chain, so the menu items reach here from any block.
    @objc func biggerText(_ sender: Any?) { changeFont(by: +1) }
    @objc func smallerText(_ sender: Any?) { changeFont(by: -1) }

    /// Cmd+Shift+L (Edit menu): put a box on every paragraph in the selection
    /// (or the caret line); when they all already have one, strip them all.
    @objc func toggleChecklist(_ sender: Any?) {
        guard let tv = activeText ?? firstTextView() else { return }
        let sel = tv.selectedRange()
        let s = tv.string as NSString
        let span = s.paragraphRange(for: sel)
        // Last first, so earlier ranges stay valid while we edit.
        var paras: [(NSRange, Bool?)] = []
        s.enumerateSubstrings(in: span, options: [.byParagraphs, .substringNotRequired]) { _, _, enclosing, _ in
            paras.append((enclosing, self.checklistState(of: enclosing, in: tv)))
        }
        if paras.isEmpty { paras = [(span, nil)] }      // empty block or a bare trailing line
        let addBoxes = paras.contains { $0.1 == nil }
        for (range, state) in paras.reversed() {
            if addBoxes {
                if state == nil { setChecklist(done: false, on: range, in: tv) }
            } else {
                setChecklist(done: nil, on: range, in: tv)
            }
        }
        if sel.length > 0 {
            let grown = (tv.string as NSString).length - s.length
            tv.setSelectedRange(NSRange(location: span.location, length: span.length + grown))
        }
    }

    /// Cmd+Shift+D (Edit menu): flip done / not done on every checklist line
    /// in the selection, or the caret line. A one-character swap per line,
    /// so nothing shifts and the selection stays put.
    @objc func toggleDone(_ sender: Any?) {
        guard let tv = activeText ?? firstTextView(), let ts = tv.textStorage else { return }
        let sel = tv.selectedRange()
        let s = tv.string as NSString
        var flips: [(NSRange, Bool)] = []
        s.enumerateSubstrings(in: s.paragraphRange(for: sel),
                              options: [.byParagraphs, .substringNotRequired]) { _, _, enclosing, _ in
            if let done = self.checklistState(of: enclosing, in: tv) {
                flips.append((NSRange(location: enclosing.location, length: 1), done))
            }
        }
        guard !flips.isEmpty else { return }
        for (range, done) in flips.reversed() {
            let glyph = String(done ? Checklist.todo : Checklist.done)
            guard tv.shouldChangeText(in: range, replacementString: glyph) else { continue }
            ts.replaceCharacters(in: range, with: glyph)     // keeps the glyph's attributes
            tv.didChangeText()
        }
        tv.setSelectedRange(sel)
        saveDebounced()
    }

    /// Enter / Backspace / Tab get bullet handling before AppKit sees them.
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.deleteBackward(_:)):
            return backspaceOutOfRule(textView) || backspaceOutOfChecklist(textView)
                || backspaceOutOfBullet(textView) || backspaceAcrossBlocks(textView)
        case #selector(NSResponder.insertNewline(_:)):
            // Return finishes a word too (see scheduleSentenceCap).
            if textView.selectedRange().length == 0 {
                scheduleSentenceCap(wordEndingAt: textView.selectedRange().location, in: textView)
            }
            return newlineOnRule(textView) || newlineInChecklist(textView) || newlineInBullet(textView)
        case #selector(NSResponder.insertTab(_:)):
            return onChecklistLine(textView) || nestBullet(textView, by: +1)
        case #selector(NSResponder.insertBacktab(_:)):
            return onChecklistLine(textView) || nestBullet(textView, by: -1)
        default:
            return false
        }
    }

    // MARK: horizontal rule

    /// Enter while sitting on a rule opens another line below.
    private func newlineOnRule(_ tv: NSTextView) -> Bool {
        guard !tv.hasMarkedText() else { return false }
        let sel = tv.selectedRange()
        guard sel.length == 0 else { return false }
        let s = tv.string as NSString
        let para = paragraphRange(in: tv, at: min(sel.location, s.length))
        let core = s.substring(with: para).trimmingCharacters(in: .whitespacesAndNewlines)
        guard core == Rule.markerString else { return false }
        return insertLineAfter(para, in: tv)
    }

    /// A space typed at the end of a line that is exactly `---` (the trigger,
    /// see shouldChangeText). The line becomes a rule and the caret lands on
    /// the fresh line under it; the space itself is never inserted.
    private func spaceOnRuleTrigger(at location: Int, in tv: NSTextView) -> Bool {
        guard !tv.hasMarkedText(), let ts = tv.textStorage else { return false }
        let s = tv.string as NSString
        guard location <= s.length else { return false }
        let para = paragraphRange(in: tv, at: location)
        let raw = s.substring(with: para)
        // Caret at the end of the dashes: nothing but a line break may follow.
        let rest = s.substring(with: NSRange(location: location, length: NSMaxRange(para) - location))
        guard rest.isEmpty || rest == "\n",
              Rule.isTriggerLine(s.substring(with: NSRange(location: para.location,
                                                             length: location - para.location)))
        else { return false }

        let hadBreak = raw.hasSuffix("\n")
        let markerLen = (Rule.markerString as NSString).length
        let body = Rule.markerString + "\n" + (hadBreak ? "\n" : "")
        let attr = NSMutableAttributedString(string: body, attributes: [
            .font: currentFont,
            .foregroundColor: ink ?? Style.textColor,
        ])
        attr.addAttribute(.paragraphStyle, value: Rule.paragraphStyle(),
                          range: NSRange(location: 0, length: markerLen + 1))
        applyingCaseFix = true
        let allowed = tv.shouldChangeText(in: para, replacementString: body)
        applyingCaseFix = false
        guard allowed else { return true }
        ts.replaceCharacters(in: para, with: attr)
        tv.didChangeText()
        tv.setSelectedRange(NSRange(location: para.location + markerLen + 1, length: 0))
        tv.typingAttributes[.font] = currentFont
        tv.typingAttributes[.foregroundColor] = ink ?? Style.textColor
        tv.typingAttributes[.paragraphStyle] = NSParagraphStyle.default
        saveDebounced()
        return true
    }

    /// Put a plain newline just after the rule paragraph and sit the caret on it.
    private func insertLineAfter(_ para: NSRange, in tv: NSTextView) -> Bool {
        guard let ts = tv.textStorage else { return false }
        let at = NSMaxRange(para)
        let nl = NSAttributedString(string: "\n", attributes: [
            .font: currentFont,
            .foregroundColor: ink ?? Style.textColor,
            .paragraphStyle: NSParagraphStyle.default,
        ])
        let r = NSRange(location: at, length: 0)
        applyingCaseFix = true
        let allowed = tv.shouldChangeText(in: r, replacementString: "\n")
        applyingCaseFix = false
        guard allowed else { return true }
        ts.replaceCharacters(in: r, with: nl)
        tv.didChangeText()
        tv.setSelectedRange(NSRange(location: at, length: 0))
        tv.typingAttributes[.font] = currentFont
        tv.typingAttributes[.foregroundColor] = ink ?? Style.textColor
        tv.typingAttributes[.paragraphStyle] = NSParagraphStyle.default
        saveDebounced()
        return true
    }

    /// Backspace on the rule, or at the start of the line right under it,
    /// removes the whole rule.
    private func backspaceOutOfRule(_ tv: NSTextView) -> Bool {
        let sel = tv.selectedRange()
        guard sel.length == 0, tv.textStorage != nil else { return false }
        let s = tv.string as NSString
        guard s.length > 0 else { return false }
        let loc = min(sel.location, s.length)
        let para = paragraphRange(in: tv, at: loc)
        if Rule.isMarkerLine(s.substring(with: para)) {
            return deleteParagraph(para, in: tv)
        }
        if loc == para.location, para.location > 0 {
            let prev = paragraphRange(in: tv, at: para.location - 1)
            if Rule.isMarkerLine(s.substring(with: prev)) {
                return deleteParagraph(prev, in: tv)
            }
        }
        return false
    }

    private func deleteParagraph(_ para: NSRange, in tv: NSTextView) -> Bool {
        guard let ts = tv.textStorage else { return false }
        applyingCaseFix = true
        let allowed = tv.shouldChangeText(in: para, replacementString: "")
        applyingCaseFix = false
        guard allowed else { return true }
        ts.replaceCharacters(in: para, with: "")
        tv.didChangeText()
        let loc = min(para.location, (tv.string as NSString).length)
        tv.setSelectedRange(NSRange(location: loc, length: 0))
        saveDebounced()
        return true
    }

    /// Insert `text` after the rule paragraph instead of into it. False when
    /// the caret isn't on a rule.
    private func redirectTypingOffRule(_ text: String, at location: Int, in tv: NSTextView) -> Bool {
        guard let ts = tv.textStorage else { return false }
        let s = tv.string as NSString
        guard s.length > 0 else { return false }
        let loc = min(location, s.length)
        let para = paragraphRange(in: tv, at: loc)
        guard Rule.isMarkerLine(s.substring(with: para)), location < NSMaxRange(para) else { return false }
        let at = NSMaxRange(para)
        var insert = text
        if !s.substring(with: para).hasSuffix("\n") { insert = "\n" + text }
        let attr = NSAttributedString(string: insert, attributes: [
            .font: currentFont,
            .foregroundColor: ink ?? Style.textColor,
            .paragraphStyle: NSParagraphStyle.default,
        ])
        let r = NSRange(location: at, length: 0)
        guard tv.shouldChangeText(in: r, replacementString: insert) else { return true }
        ts.replaceCharacters(in: r, with: attr)
        tv.didChangeText()
        tv.setSelectedRange(NSRange(location: at + (insert as NSString).length, length: 0))
        saveDebounced()
        return true
    }

    // MARK: bullets

    /// The paragraph (line) containing `location`, newline included.
    private func paragraphRange(in tv: NSTextView, at location: Int) -> NSRange {
        let s = tv.string as NSString
        return s.paragraphRange(for: NSRange(location: min(location, s.length), length: 0))
    }

    /// Nesting level if the paragraph at `range` is a bullet line, else nil.
    private func bulletLevel(of range: NSRange, in tv: NSTextView) -> Int? {
        Bullets.level(of: (tv.string as NSString).substring(with: range))
    }

    /// True when the space being typed at `location` would complete a "- " or
    /// "* " trigger: the paragraph so far is exactly one trigger character.
    private func startsBulletTrigger(at location: Int, in tv: NSTextView) -> Bool {
        let para = paragraphRange(in: tv, at: location)
        guard location == para.location + 1 else { return false }
        let s = tv.string as NSString
        guard let scalar = Unicode.Scalar(s.character(at: para.location)) else { return false }
        return Bullets.triggers.contains(Character(scalar))
    }

    /// Make the paragraph at `range` a bullet at `level` (nil removes the
    /// bullet). Rewrites the prefix and paragraph style as one undoable edit
    /// and leaves the cursor where it was, relative to the text.
    private func setBullet(level: Int?, on range: NSRange, in tv: NSTextView) {
        guard let ts = tv.textStorage else { return }
        let s = tv.string as NSString
        let text = s.substring(with: range)
        // Strip a "- "/"* " trigger or an existing bullet prefix.
        var stripLen = 0
        if Bullets.level(of: text) != nil { stripLen = 2 }
        else if let f = text.first, Bullets.triggers.contains(f) {
            stripLen = text.dropFirst().first == " " ? 2 : 1
        }
        let newPrefix = level.map(Bullets.prefix(level:)) ?? ""
        let old = NSRange(location: range.location, length: stripLen)
        let sel = tv.selectedRange()
        guard tv.shouldChangeText(in: old, replacementString: newPrefix) else { return }
        ts.beginEditing()
        ts.replaceCharacters(in: old, with: NSAttributedString(
            string: newPrefix, attributes: [.font: currentFont, .foregroundColor: ink ?? Style.textColor]))
        let para = NSRange(location: range.location, length: range.length - stripLen + (newPrefix as NSString).length)
        if let lvl = level {
            ts.addAttribute(.paragraphStyle, value: Bullets.paragraphStyle(level: lvl, font: currentFont), range: para)
        } else {
            ts.removeAttribute(.paragraphStyle, range: para)
        }
        ts.endEditing()
        tv.didChangeText()
        // Keep the caret on the same character it was on, shifted by the
        // prefix change; never before the new prefix.
        let delta = (newPrefix as NSString).length - stripLen
        var loc = sel.location
        if sel.location >= range.location {
            loc = max(loc + delta, range.location + (newPrefix as NSString).length)
        }
        tv.setSelectedRange(NSRange(location: min(max(loc, 0), (tv.string as NSString).length), length: 0))
        tv.typingAttributes[.paragraphStyle] = level.map { Bullets.paragraphStyle(level: $0, font: currentFont) }
        saveDebounced()
    }

    /// Enter on a bullet line: an empty bullet ends the list, otherwise the
    /// next line starts with the same bullet.
    private func newlineInBullet(_ tv: NSTextView) -> Bool {
        let sel = tv.selectedRange()
        let para = paragraphRange(in: tv, at: sel.location)
        guard let lvl = bulletLevel(of: para, in: tv) else { return false }
        let s = tv.string as NSString
        let body = s.substring(with: para).dropFirst(2).trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty {
            setBullet(level: nil, on: para, in: tv)
            return true
        }
        let insert = "\n" + Bullets.prefix(level: lvl)
        guard tv.shouldChangeText(in: sel, replacementString: insert) else { return true }
        tv.textStorage?.replaceCharacters(in: sel, with: NSAttributedString(
            string: insert, attributes: [.font: currentFont, .foregroundColor: ink ?? Style.textColor,
                                         .paragraphStyle: Bullets.paragraphStyle(level: lvl, font: currentFont)]))
        tv.didChangeText()
        tv.setSelectedRange(NSRange(location: sel.location + (insert as NSString).length, length: 0))
        saveDebounced()
        return true
    }

    /// Backspace with the caret right after the bullet prefix removes the
    /// bullet instead of eating the space.
    private func backspaceOutOfBullet(_ tv: NSTextView) -> Bool {
        let sel = tv.selectedRange()
        guard sel.length == 0 else { return false }
        let para = paragraphRange(in: tv, at: sel.location)
        guard bulletLevel(of: para, in: tv) != nil, sel.location == para.location + 2 else { return false }
        setBullet(level: nil, on: para, in: tv)
        return true
    }

    /// Tab / Shift+Tab on bullet lines nests them one level in or out. Falls
    /// through (inserts a real tab) when the caret isn't on a bullet.
    private func nestBullet(_ tv: NSTextView, by delta: Int) -> Bool {
        let sel = tv.selectedRange()
        let s = tv.string as NSString
        let span = s.paragraphRange(for: sel)
        // Collect the bullet paragraphs in the selection, last first so
        // earlier ranges stay valid while we edit.
        var paras: [(NSRange, Int)] = []
        s.enumerateSubstrings(in: span, options: [.byParagraphs, .substringNotRequired]) { _, _, enclosing, _ in
            if let lvl = self.bulletLevel(of: enclosing, in: tv) { paras.append((enclosing, lvl)) }
        }
        guard !paras.isEmpty else { return false }
        for (range, lvl) in paras.reversed() {
            let next = max(0, min(lvl + delta, Bullets.maxLevel))
            if next != lvl { setBullet(level: next, on: range, in: tv) }
        }
        if sel.length > 0 { tv.setSelectedRange(s.paragraphRange(for: sel)) }
        return true
    }

    // MARK: checklists

    /// Done state if the paragraph at `range` is a checklist line, else nil.
    private func checklistState(of range: NSRange, in tv: NSTextView) -> Bool? {
        Checklist.state(of: (tv.string as NSString).substring(with: range))
    }

    /// True when the caret's paragraph is a checklist line. Tab / Shift+Tab
    /// are swallowed there: boxes don't nest, and a tab character would
    /// break the prefix.
    private func onChecklistLine(_ tv: NSTextView) -> Bool {
        checklistState(of: paragraphRange(in: tv, at: tv.selectedRange().location), in: tv) != nil
    }

    /// True when the space being typed at `location` would complete a "[] "
    /// or "[ ] " trigger: the paragraph so far is exactly the brackets.
    private func startsChecklistTrigger(at location: Int, in tv: NSTextView) -> Bool {
        let para = paragraphRange(in: tv, at: location)
        let sofar = (tv.string as NSString).substring(with: NSRange(location: para.location,
                                                                     length: location - para.location))
        return sofar == "[]" || sofar == "[ ]"
    }

    /// Make the paragraph at `range` a checklist line (nil removes the box).
    /// Strips a "[]"/"[ ]" trigger, an existing box, or a bullet prefix (a
    /// line is one or the other), rewrites the prefix and paragraph style
    /// as one undoable edit, and leaves the caret on the same character.
    private func setChecklist(done: Bool?, on range: NSRange, in tv: NSTextView) {
        guard let ts = tv.textStorage else { return }
        let text = (tv.string as NSString).substring(with: range)
        var stripLen = 0
        if Checklist.state(of: text) != nil || Bullets.level(of: text) != nil { stripLen = 2 }
        else if text.hasPrefix("[ ]") { stripLen = 3 }
        else if text.hasPrefix("[]") { stripLen = 2 }
        let newPrefix = done.map(Checklist.prefix(done:)) ?? ""
        let old = NSRange(location: range.location, length: stripLen)
        let sel = tv.selectedRange()
        guard tv.shouldChangeText(in: old, replacementString: newPrefix) else { return }
        ts.beginEditing()
        ts.replaceCharacters(in: old, with: NSAttributedString(
            string: newPrefix, attributes: [.font: currentFont, .foregroundColor: ink ?? Style.textColor]))
        let para = NSRange(location: range.location, length: range.length - stripLen + (newPrefix as NSString).length)
        if done != nil {
            ts.addAttribute(.paragraphStyle, value: Checklist.paragraphStyle(font: currentFont), range: para)
        } else {
            ts.removeAttribute(.paragraphStyle, range: para)
        }
        ts.endEditing()
        tv.didChangeText()
        let delta = (newPrefix as NSString).length - stripLen
        var loc = sel.location
        if sel.location >= range.location {
            loc = max(loc + delta, range.location + (newPrefix as NSString).length)
        }
        tv.setSelectedRange(NSRange(location: min(max(loc, 0), (tv.string as NSString).length), length: 0))
        tv.typingAttributes[.paragraphStyle] = done == nil ? nil : Checklist.paragraphStyle(font: currentFont)
        saveDebounced()
    }

    /// Enter on a checklist line: an empty box ends the list, otherwise the
    /// next line starts with a fresh box.
    private func newlineInChecklist(_ tv: NSTextView) -> Bool {
        let sel = tv.selectedRange()
        let para = paragraphRange(in: tv, at: sel.location)
        guard checklistState(of: para, in: tv) != nil else { return false }
        let s = tv.string as NSString
        let body = s.substring(with: para).dropFirst(2).trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty {
            setChecklist(done: nil, on: para, in: tv)
            return true
        }
        let insert = "\n" + Checklist.prefix(done: false)
        guard tv.shouldChangeText(in: sel, replacementString: insert) else { return true }
        tv.textStorage?.replaceCharacters(in: sel, with: NSAttributedString(
            string: insert, attributes: [.font: currentFont, .foregroundColor: ink ?? Style.textColor,
                                         .paragraphStyle: Checklist.paragraphStyle(font: currentFont)]))
        tv.didChangeText()
        tv.setSelectedRange(NSRange(location: sel.location + (insert as NSString).length, length: 0))
        saveDebounced()
        return true
    }

    /// Backspace with the caret right after the box removes the box instead
    /// of eating the space.
    private func backspaceOutOfChecklist(_ tv: NSTextView) -> Bool {
        let sel = tv.selectedRange()
        guard sel.length == 0 else { return false }
        let para = paragraphRange(in: tv, at: sel.location)
        guard checklistState(of: para, in: tv) != nil, sel.location == para.location + 2 else { return false }
        setChecklist(done: nil, on: para, in: tv)
        return true
    }

    /// Backspace with the cursor at the very start of a top-level text block:
    /// AppKit can't delete across separate text views, which is what made the
    /// blank line under a collapsed section undeletable. An empty block gets
    /// removed outright; a non-empty one merges into a preceding text block.
    /// Returns false to let the text view handle every normal backspace.
    private func backspaceAcrossBlocks(_ tv: NSTextView) -> Bool {
        let sel = tv.selectedRange()
        guard sel.location == 0, sel.length == 0,
              let col = column(containing: tv),
              let idx = col.stack.arrangedSubviews.firstIndex(where: { $0 === tv }),
              idx > 0 else { return false }
        let prev = blockViews(in: col)[idx - 1]

        if tv.string.isEmpty {
            removeBlockView(tv)
            focusEnd(of: prev)
            saveDebounced()
            return true
        }
        // Two adjacent top-level text blocks (left over from a deleted
        // section) → glue this one onto the end of the previous.
        if let prevTV = prev as? GrowingTextView, let ts = tv.textStorage {
            let joinAt = (prevTV.string as NSString).length
            prevTV.textStorage?.append(
                ts.attributedSubstring(from: NSRange(location: 0, length: ts.length)))
            prevTV.invalidateIntrinsicContentSize()
            removeBlockView(tv)
            prevTV.setSelectedRange(NSRange(location: joinAt, length: 0))
            window.makeFirstResponder(prevTV)
            saveDebounced()
            return true
        }
        // Previous block is a section: don't merge content into the fold,
        // just hop the cursor up into it.
        focusEnd(of: prev)
        return true
    }

    private func removeBlockView(_ v: NSView) {
        guard let col = column(containing: v) else { return }
        if let at = activeText, at === v { activeText = nil }
        col.stack.removeArrangedSubview(v)
        v.removeFromSuperview()
        ensureNonEmpty(col)
    }

    /// Put the cursor at the end of a block — a collapsed section takes focus
    /// on its title instead (its body view is hidden).
    private func focusEnd(of block: BlockView) {
        if let sv = block as? SectionView, sv.isCollapsed {
            sv.focusTitle()
            return
        }
        let tv = block.primaryTextView
        tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        window.makeFirstResponder(tv)
    }

    /// Selecting text copies it, TUI-style — no Cmd+C. Empty selections
    /// (just parking the caret) leave the clipboard alone so a click doesn't
    /// wipe whatever you copied last. A title-field's click-to-focus
    /// select-all is ignored for the same reason.
    ///
    /// NSTextView drag-selects inside mouseDown's tracking loop, so
    /// currentEvent stays .leftMouseDown the whole time — don't filter
    /// on dragged/up or this never fires.
    private func copySelectionIfChosen(_ tv: NSTextView) {
        let sel = tv.selectedRange()
        guard sel.length > 0 else { return }
        if tv.isFieldEditor,
           sel.location == 0, sel.length == (tv.string as NSString).length,
           let e = NSApp.currentEvent,
           e.clickCount == 1,
           e.type == .leftMouseDown || e.type == .leftMouseUp {
            return
        }
        tv.copy(nil)
        let n = (tv.string as NSString).substring(with: sel).count
        showCopyToast(chars: n)
    }

    /// Green readout at the bottom of the note. Stays put while the selection
    /// is still growing, then fades after a beat so it doesn't sit there.
    private func showCopyToast(chars: Int) {
        let unit = chars == 1 ? "char" : "chars"
        copyToast.stringValue = "\(chars) \(unit) copied to clipboard"
        copyToast.isHidden = false
        copyToast.alphaValue = 1
        copyToastHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.35
                self.copyToast.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, self.copyToast.alphaValue == 0 else { return }
                self.copyToast.isHidden = true
            })
        }
        copyToastHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }

    /// Track which block is active and the size at its cursor/selection so
    /// `currentFont`, the stepper, and the readout follow what you're editing.
    func textViewDidChangeSelection(_ notification: Notification) {
        guard let tv = notification.object as? NSTextView else { return }
        copySelectionIfChosen(tv)
        activeText = tv
        activeTitleSection = nil    // cursor is back in a body block
        let sel = tv.selectedRange()
        guard let ts = tv.textStorage else { return }
        var font: NSFont?
        var color: NSColor?
        if sel.length > 0, ts.length > 0 {
            let at = min(sel.location, ts.length - 1)
            font = ts.attribute(.font, at: at, effectiveRange: nil) as? NSFont
            color = ts.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor
        } else if sel.location > 0, ts.length > 0 {
            let at = min(sel.location - 1, ts.length - 1)
            font = ts.attribute(.font, at: at, effectiveRange: nil) as? NSFont
            color = ts.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor
        } else {
            font = tv.typingAttributes[.font] as? NSFont
            color = tv.typingAttributes[.foregroundColor] as? NSColor
        }
        if !adoptingInkSuppressed { adoptInk(at: color) }
        guard let f = font else { return }
        currentFont = f
        fontSize = f.pointSize
        sizeLabel.stringValue = "\(Style.sizeRank(f.pointSize))"
    }

    // MARK: window delegate

    /// Section titles get our own field editor — same editor for every title,
    /// exactly like the window's stock one, but it knows how to turn a drag off
    /// a selected title into a section move. Anything else keeps the default.
    func windowWillReturnFieldEditor(_ sender: NSWindow, to client: Any?) -> Any? {
        guard let field = client as? NSTextField, section(owning: field) != nil else { return nil }
        let editor = titleEditor ?? {
            let e = TitleFieldEditor(frame: .zero)
            e.isFieldEditor = true
            titleEditor = e
            return e
        }()
        editor.onDragOut = { [weak self] field in
            guard let self, let section = self.section(owning: field) else { return }
            self.dragSection(section)
        }
        return editor
    }

    /// The section whose header is `field`, if it's one of ours.
    private func section(owning field: NSTextField) -> SectionView? {
        allBlockViews.compactMap { $0 as? SectionView }.first { $0.ownsTitleField(field) }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        applyTint(focused: true)
        restoreCursor()
        meetingButton?.isHidden = !whisperAppExists()
    }

    /// Coming back from another app puts the cursor right back where it was —
    /// no re-clicking into the text and hunting for your spot. The text view
    /// keeps its selection while the window is idle; this just re-arms it as
    /// first responder and scrolls the caret into view. A section title gets
    /// its cursor parked at the end instead (re-focusing a text field selects
    /// everything, and typing would then wipe the title).
    private func restoreCursor() {
        if let s = activeTitleSection {
            s.focusTitle()
            if let ed = window.fieldEditor(false, for: nil) as? NSTextView {
                ed.setSelectedRange(NSRange(location: (ed.string as NSString).length, length: 0))
            }
            return
        }
        guard let tv = activeText, tv.window === window else { return }
        if window.firstResponder !== tv { window.makeFirstResponder(tv) }
        tv.scrollRangeToVisible(tv.selectedRange())
    }

    func windowDidResignKey(_ notification: Notification) {
        applyTint(focused: false)
        setSizeMenu(open: false)
        // persist(), not an unconditional save: this also fires while the
        // window is closing, AFTER windowWillClose already deleted an empty
        // note's file — a plain saveNow here resurrected the file and left
        // ghost "Untitled" notes in the lists. A discarded note skips it
        // outright: the manager is removing that file, so any write here is a
        // race to rewrite what's being deleted.
        if discarding { return }
        persist()
    }

    func windowDidMove(_ notification: Notification) {
        saveDebounced()
        manager?.noteDidMove(self)      // might be a drag toward another note
    }
    func windowDidResize(_ notification: Notification) { saveDebounced() }

    func windowWillClose(_ notification: Notification) {
        // When discarding (deleted from the switcher), skip saving entirely —
        // the manager removes the file. Otherwise: empty notes leave no trace,
        // real ones flush to disk.
        if discarding {
            manager?.controllerDidClose(self)
            return
        }
        persist()
        manager?.controllerDidClose(self)
    }

    /// The one rule every save path shares: a note with real content flushes
    /// to disk, an empty one leaves no file behind (deleting any file it
    /// wrote earlier).
    private func persist() {
        if isEmpty { store.delete() } else { store.saveNow(snapshot()) }
    }

    /// Close this note's window without saving — used when the note is being
    /// deleted, so `windowWillClose` doesn't rewrite the file we're removing.
    func discard() {
        discarding = true
        window.close()
    }

    /// Called on app quit — same rule as closing: an empty note leaves no
    /// file behind, a real one flushes to disk.
    func flush() { persist() }
}

// MARK: - Manager

/// Owns all open notes. Restores the main note on launch, spawns new ones, and
/// puts a menu-bar switcher up so any saved note can be reopened. The app is a
/// menu-bar resident: closing every window leaves the switcher, not a quit.
final class NotesManager: NSObject, NSMenuDelegate {
    private var controllers: [NoteController] = []
    private var statusItem: NSStatusItem?
    // Drag-to-dock state: the note being dragged, the ~30Hz mouse watcher,
    // and the note edge currently glowing as the merge target.
    private weak var draggingNote: NoteController?
    private var dockTimer: Timer?
    // The edge currently hovered. It only becomes a merge (and only glows)
    // once it has been held for Style.dockDwell — `armed`.
    private var dockCandidate: (target: NoteController, side: DockSide,
                                since: Date, armed: Bool)?
    // Set during a tear-out drag so the freshly extracted note can't dock
    // straight back into the note it was just pulled from.
    var dockingSuppressed = false

    func start() {
        setupStatusItem()
        NoteStore.deleteBlankSaved()    // sweep ghost "Untitled" files first
        NoteStore.mirrorAllSaved()      // bring the Markdown mirror up to date

        // Restore only the main note (most recently edited) so a reload opens a
        // single window. Other saved notes stay on disk and are reachable from
        // the menu-bar switcher; the "+" button still spawns more.
        if let main = NoteStore.loadMostRecent() {
            open(main)
        } else if let migrated = NoteStore.migrateLegacyNote() {
            open(migrated)                          // one-time import of old note.txt
        } else if let welcome = WelcomeNote.makeIfNeeded() {
            open(welcome)                           // first launch ever: the tour
        } else {
            newNote()
        }
    }

    /// The frontmost visible note whose window is under `screenPoint` — how a
    /// fold dragged out of one note finds the note it's being carried onto.
    func note(at screenPoint: NSPoint) -> NoteController? {
        controllers
            .sorted { $0.windowRef.orderedIndex < $1.windowRef.orderedIndex }
            .first { $0.windowRef.isVisible && $0.windowRef.frame.contains(screenPoint) }
    }

    // MARK: drag-to-dock (conjoining notes)

    /// A note window moved. If the user is mid-drag, start watching the mouse
    /// at ~30Hz: while the button is down, glow whichever other note's edge it
    /// hovers; when it lifts inside a dock zone, conjoin the two notes. The
    /// window server handles the drag itself (isMovableByWindowBackground), so
    /// polling is the one reliable way to see both the hover and the release —
    /// windowDidMove stops firing whenever the mouse pauses.
    func noteDidMove(_ c: NoteController) {
        guard !dockingSuppressed,
              NSEvent.pressedMouseButtons & 1 != 0 else { return }  // programmatic setFrame
        draggingNote = c
        guard dockTimer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            self?.dockTick()
        }
        // .common, not scheduledTimer: window drags can hold the run loop in
        // event-tracking mode, where a default-mode timer never fires.
        RunLoop.main.add(t, forMode: .common)
        dockTimer = t
    }

    private func dockTick() {
        guard let dragged = draggingNote, NSEvent.pressedMouseButtons & 1 != 0 else {
            finishDrag()
            return
        }
        // Magnet test on the windows themselves, not the mouse: the dragged
        // note's near edge sitting over (or within a small gap of) a target's
        // edge — with real vertical overlap — reads as "wants to join". The
        // mouse can be anywhere on the dragged note.
        let df = dragged.windowRef.frame
        var found: (NoteController, DockSide)?
        // Front-to-back (orderedIndex 0 is frontmost — NSApp.orderedWindows
        // can omit panels), so stacked notes resolve to the one on top.
        for target in controllers.sorted(by: { $0.windowRef.orderedIndex < $1.windowRef.orderedIndex }) {
            guard target !== dragged, target.windowRef.isVisible else { continue }
            let f = target.windowRef.frame
            let overlapY = min(df.maxY, f.maxY) - max(df.minY, f.minY)
            guard overlapY >= min(60, min(df.height, f.height) / 3) else { continue }
            // Dragged sits to the right: its left edge anywhere from the
            // target's midline to a 40pt gap past its right edge.
            if df.minX > f.midX, df.minX < f.maxX + 40 { found = (target, .right); break }
            // Mirrored for the left side.
            if df.maxX < f.midX, df.maxX > f.minX - 40 { found = (target, .left); break }
        }
        if let f = found {
            if let c = dockCandidate, c.target === f.0, c.side == f.1 {
                // Same edge, still held: arm (and glow) after the dwell.
                if !c.armed, Date().timeIntervalSince(c.since) >= Style.dockDwell {
                    dockCandidate?.armed = true
                    f.0.showDockGlow(f.1)
                }
            } else {
                // New edge: the dwell clock starts over.
                dockCandidate?.target.showDockGlow(nil)
                dockCandidate = (f.0, f.1, Date(), false)
            }
        } else {
            dockCandidate?.target.showDockGlow(nil)
            dockCandidate = nil
        }
    }

    /// The drag ended (mouse up). Merge only if the hover armed (glowing).
    private func finishDrag() {
        dockTimer?.invalidate()
        dockTimer = nil
        let candidate = dockCandidate
        dockCandidate = nil
        candidate?.target.showDockGlow(nil)
        let dragged = draggingNote
        draggingNote = nil
        guard let dragged, let c = candidate, c.armed else { return }
        commitMerge(dragged: dragged, into: c.target, side: c.side)
    }

    /// Conjoin: the dragged note's columns join `target` on `side` and the
    /// dragged note (window + file) is absorbed. The combined note keeps the
    /// target's own frame — same width, same height, same spot — and the
    /// arriving columns share out the width that's already there.
    private func commitMerge(dragged: NoteController, into target: NoteController, side: DockSide) {
        let cols = dragged.snapshotColumns()
        let widths = dragged.columnWidths()
        dragged.discard()                       // close without saving
        NoteStore(id: dragged.id).delete()      // its content lives in target now
        target.adoptColumns(cols, on: side, arriving: widths)
        target.focus()
    }

    /// A column torn out of a conjoined note becomes its own note under the
    /// cursor. The caller (dragOutColumn) keeps it following the mouse.
    @discardableResult
    func spawnExtractedNote(blocks: [Block], fontSize: CGFloat, size: NSSize) -> NoteController {
        var data = NoteData(id: UUID().uuidString, fontSize: fontSize, blocks: blocks)
        let mouse = NSEvent.mouseLocation
        data.frame = [mouse.x - size.width / 2, mouse.y - size.height + 20,
                      size.width, size.height]
        let c = open(data)
        c.flush()                               // its file exists on disk right away
        c.windowRef.makeKeyAndOrderFront(nil)
        return c
    }

    // MARK: menu-bar switcher

    /// Status-item glyph: Debrief's 16x16 pixel speech bubble, centered in
    /// 18x18. Template image so it takes the menu bar's tint like a system icon.
    private static func menuBarGlyph() -> NSImage {
        let img = speechBubbleImage()
        img.accessibilityDescription = "Postit"
        return img
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        // The item only joins the menu bar layout when the app is launched
        // through LaunchServices (Finder, `open -a`). Exec'ing the raw
        // Contents/MacOS binary parks the icon off the bar - and keeps doing
        // so for the rest of the login session, even for later proper
        // launches - so LaunchAgents and scripts must start the app with
        // `open -a`, never the bare binary.
        if let button = item.button {
            button.image = Self.menuBarGlyph()
            button.toolTip = "Postit notes"
        }
        let menu = NSMenu()
        menu.delegate = self                        // rebuilt every time it opens
        item.menu = menu
        statusItem = item
    }

    /// Rebuild the menu-bar switcher each time it opens so it always reflects the
    /// current set of saved notes and which ones are open.
    func menuNeedsUpdate(_ menu: NSMenu) { populateSwitcher(menu) }

    /// One row of the switcher menu: click the title to open the note, click
    /// the ✕ pinned to the right edge to delete it. A custom view because a
    /// standard menu item can't host a second click target, so it repaints its
    /// own hover highlight the way AppKit would.
    private final class NoteRowView: NSView {
        var onOpen: (() -> Void)?
        var onDelete: (() -> Void)?
        private let label = NSTextField(labelWithString: "")
        private var hovered = false {
            didSet {
                needsDisplay = true
                label.textColor = hovered ? .selectedMenuItemTextColor : .labelColor
            }
        }

        init(title: String) {
            super.init(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
            label.stringValue = title
            label.font = NSFont.menuFont(ofSize: 0)
            label.lineBreakMode = .byTruncatingTail
            label.frame = NSRect(x: 14, y: 3, width: 192, height: 18)
            label.autoresizingMask = [.width]
            addSubview(label)

            let x = NSButton(frame: NSRect(x: 212, y: 4, width: 20, height: 16))
            x.title = ""
            x.isBordered = false
            x.setButtonType(.momentaryChange)
            x.image = symbolImage("xmark", point: 9)
            x.contentTintColor = .secondaryLabelColor
            x.toolTip = "Delete note"
            x.target = self
            x.action = #selector(deleteTapped)
            x.autoresizingMask = [.minXMargin]
            addSubview(x)
        }

        required init?(coder: NSCoder) { fatalError("unused") }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds,
                                           options: [.mouseEnteredAndExited, .activeAlways],
                                           owner: self, userInfo: nil))
        }

        override func mouseEntered(with event: NSEvent) { hovered = true }
        override func mouseExited(with event: NSEvent)  { hovered = false }

        override func draw(_ dirtyRect: NSRect) {
            guard hovered else { return }
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0),
                         xRadius: 4, yRadius: 4).fill()
        }

        override func mouseUp(with event: NSEvent) { finish { self.onOpen?() } }
        @objc private func deleteTapped() { finish { self.onDelete?() } }

        /// Close the menu first, then run the action — an alert (delete
        /// confirm) can't run while the menu is still tracking the mouse.
        private func finish(_ action: @escaping () -> Void) {
            hovered = false
            enclosingMenuItem?.menu?.cancelTracking()
            DispatchQueue.main.async(execute: action)
        }
    }

    /// Fill a menu with the saved-note list (each row opens on click, deletes
    /// via its ✕) + Quit. Shared by the menu-bar item and the in-note toolbar
    /// dropdown so they never drift.
    private func populateSwitcher(_ menu: NSMenu) {
        menu.removeAllItems()

        let heads = orderedHeads()
        let openByID = Dictionary(controllers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        if heads.isEmpty {
            let empty = NSMenuItem(title: "No saved notes", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for head in heads {
                let title = openByID[head.id]?.displayTitle ?? head.title
                let row = NoteRowView(title: title)
                row.onOpen = { [weak self] in self?.openNote(id: head.id) }
                row.onDelete = { [weak self] in self?.confirmDelete(id: head.id, title: title) }
                let mi = NSMenuItem()
                mi.view = row
                menu.addItem(mi)
            }
        }

        menu.addItem(.separator())
        let grain = NSMenuItem()
        grain.view = GrainSliderRow()
        menu.addItem(grain)
        menu.addItem(.separator())
        if whisperAppExists() {
            let start = NSMenuItem(title: "Start meeting",
                                   action: #selector(startMeetingClicked(_:)),
                                   keyEquivalent: "")
            start.target = self
            menu.addItem(start)
            menu.addItem(.separator())
        }
        let tour = NSMenuItem(title: "Welcome note",
                              action: #selector(welcomeClicked(_:)),
                              keyEquivalent: "")
        tour.target = self
        menu.addItem(tour)
        menu.addItem(NSMenuItem(title: "Quit Postit",
                                action: #selector(NSApplication.terminate(_:)),
                                keyEquivalent: "q"))
    }

    /// Menu bar → Welcome note: a fresh copy of the first-launch tour.
    func openWelcome() {
        let c = open(WelcomeNote.make())
        c.windowRef.makeKeyAndOrderFront(nil)
        controllers.forEach { $0.refreshDrawer() }
    }
    @objc private func welcomeClicked(_ sender: Any?) { openWelcome() }

    func startMeeting() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-n", "-a", "Whisper", "--args", "--meeting"]
        try? p.run()
    }

    @objc private func startMeetingClicked(_ sender: Any?) { startMeeting() }

    // MARK: note order (drawer)

    private static let orderKey = "NoteOrder"

    /// Every saved note in the user's order: the saved id list first (ids
    /// whose file is gone are dropped), then anything new at the bottom in
    /// creation order. Never auto-sorted by edit time - notes stay where you
    /// put them.
    private func orderedHeads() -> [(id: String, title: String)] {
        let heads = NoteStore.loadHeads()
        let saved = UserDefaults.standard.stringArray(forKey: Self.orderKey) ?? []
        let byID = Dictionary(heads.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [(id: String, title: String)] = []
        var seen = Set<String>()
        for id in saved { if let h = byID[id], seen.insert(id).inserted { out.append(h) } }
        for h in heads where !seen.contains(h.id) { out.append(h) }
        return out
    }

    /// The drawer's rows: ordered, with live titles for open notes.
    func drawerEntries() -> [(id: String, title: String)] {
        let openByID = Dictionary(controllers.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return orderedHeads().map { ($0.id, openByID[$0.id]?.displayTitle ?? $0.title) }
    }

    /// A row was dragged to a new slot: persist the full order and refresh
    /// every open drawer so they all agree.
    func setNoteOrder(_ ids: [String]) {
        UserDefaults.standard.set(ids, forKey: Self.orderKey)
        controllers.forEach { $0.refreshDrawer() }
    }

    /// Front an already-open note, or load it from disk and open it.
    func openNote(id: String) {
        if let existing = controllers.first(where: { $0.id == id }) {
            existing.focus()
        } else if let data = NoteStore.load(id: id) {
            let c = open(data)
            c.focus()
        }
    }

    /// Confirm, then permanently delete a saved note (file + any open window).
    func confirmDelete(id: String, title: String) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(title.isEmpty ? "this note" : title)”?"
        alert.informativeText = "Postit deletes the note’s file. There is no undo in the app, though a backup may still hold a copy."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            deleteNote(id: id)
        }
    }

    /// Discard any open window for the note (without re-saving it) and remove
    /// its file from disk.
    private func deleteNote(id: String) {
        if let c = controllers.first(where: { $0.id == id }) { c.discard() }
        NoteStore(id: id).delete()
        controllers.forEach { $0.refreshDrawer() }
    }

    @discardableResult
    private func open(_ data: NoteData) -> NoteController {
        let c = NoteController(data: data, manager: self)
        controllers.append(c)
        return c
    }

    /// Dock click / Cmd-Tab with no windows open: bring back the last note.
    func reopen() {
        if let front = controllers.last {
            front.focus()
        } else if let main = NoteStore.loadMostRecent() {
            open(main).focus()
        } else {
            newNote()
        }
    }

    func newNote(beside source: NoteController? = nil) {
        var data = NoteData(id: UUID().uuidString)
        // Same size as the note it came from, stepped to the side in the
        // current zigzag direction, so it isn't hidden behind that note.
        if let from = source ?? (NSApp.keyWindow?.delegate as? NoteController) ?? controllers.last {
            data.frame = from.frameForNotePoppedOut()
        }
        let c = open(data)
        c.windowRef.makeKeyAndOrderFront(nil)
        controllers.forEach { $0.refreshDrawer() }   // it lists once it has text
    }

    /// A note created from a file handed to the app (Finder "Open With…" or
    /// `open -a Postit note.md`). Markdown is split into title + sections;
    /// a file with no headings stays one text block.
    func newNote(fromFileText text: String) {
        let imported = MarkdownImport.parse(text)
        var data = NoteData(id: UUID().uuidString,
                            text: imported.title,
                            blocks: imported.blocks)
        if let from = NSApp.keyWindow?.delegate as? NoteController ?? controllers.last {
            data.frame = from.frameForNotePoppedOut()
        }
        let c = open(data)
        c.flush()                               // its file exists on disk right away
        c.windowRef.makeKeyAndOrderFront(nil)
        controllers.forEach { $0.refreshDrawer() }
    }

    func controllerDidClose(_ c: NoteController) {
        controllers.removeAll { $0 === c }
        // No terminate on empty: the app lives in the menu bar so a closed note
        // can be reopened from the switcher. Quit via that menu or Cmd+Q.
    }

    /// Bring the most recent note to the front (Dock click / reopen).
    func focusFront() { controllers.last?.focus() }

    func flushAll() { controllers.forEach { $0.flush() } }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let notes = NotesManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        notes.start()
        // `open -a Postit --args --welcome`: also open a copy of the tour.
        if CommandLine.arguments.contains("--welcome") { notes.openWelcome() }
        CurrencyRates.shared.refreshIfStale()   // for :math currency lines
    }

    /// Cmd+N from the menu, and Cmd+T from the key monitor below.
    @objc func newNote(_ sender: Any?) {
        if let e = NSApp.currentEvent, e.type == .keyDown, e.isARepeat { return }
        notes.newNote()
    }

    /// The app boots as `.accessory` (menu-bar icon, no Dock tile), but an
    /// accessory app that becomes frontmost owns a menu bar it can't draw:
    /// macOS leaves the previous app's menu titles up there and they go dead
    /// until you click another app. So while a note has focus, promote to a
    /// regular app (real Postit/Edit menus, a Dock tile for the moment) and
    /// drop back to accessory as soon as focus leaves.
    func applicationDidBecomeActive(_ notification: Notification) {
        guard NSApp.activationPolicy() != .regular, !promoting else { return }
        promoting = true
        NSApp.setActivationPolicy(.regular)
        // The menu bar only redraws when an app *becomes* active, and we
        // already are — `activate` on an active app is a no-op. Bounce
        // focus to the Dock for a beat and take it straight back so the
        // system installs our menus.
        if let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first {
            dock.activate(options: [])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            NSApp.activate(ignoringOtherApps: true)
            self.promoting = false
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        guard !promoting else { return }   // the Dock bounce above, not a real switch-away
        NSApp.setActivationPolicy(.accessory)
    }

    /// True during the Dock bounce so the resign handler doesn't undo it.
    private var promoting = false

    /// Files handed to the app (Finder "Open With…", `open -a Postit x.md`):
    /// each becomes a new note holding the file's text.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            notes.newNote(fromFileText: text)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Dock / Cmd-Tab back in with no notes open: restore the last one.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // A note buried behind other apps counts as "visible", so raise it —
        // reopening should always end with a note in front.
        if flag { notes.focusFront() } else { notes.reopen() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        notes.flushAll()
    }
}

// MARK: - Boot

/// Minimal menu so Cmd+Q / Cmd+X/C/V/A / Cmd+W work in the text view.
private func makeMainMenu() -> NSMenu {
    let menu = NSMenu()

    let appItem = NSMenuItem()
    let appMenu = NSMenu()
    // nil target → travels the responder chain to the app delegate.
    appMenu.addItem(withTitle: "New Note", action: #selector(AppDelegate.newNote(_:)), keyEquivalent: "n")
    // Cmd+T is the other "open a note", same action. A second row would just
    // repeat the title, so the monitor below catches T and this row shows N.
    appMenu.addItem(withTitle: "Show Sidebar", action: #selector(NoteController.toggleSidebar(_:)), keyEquivalent: "s")
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "Quit Postit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appItem.submenu = appMenu
    menu.addItem(appItem)

    let editItem = NSMenuItem()
    let editMenu = NSMenu(title: "Edit")
    // Undo/Redo travel the responder chain to the focused view's undo manager
    // — without these items Cmd+Z never dispatches at all.
    editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    editMenu.addItem(.separator())
    editMenu.addItem(withTitle: "Cut",        action: #selector(NSText.cut(_:)),       keyEquivalent: "x")
    editMenu.addItem(withTitle: "Copy",       action: #selector(NSText.copy(_:)),      keyEquivalent: "c")
    editMenu.addItem(withTitle: "Paste",      action: #selector(NSText.paste(_:)),     keyEquivalent: "v")
    editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editMenu.addItem(.separator())
    editMenu.addItem(withTitle: "Bigger Text",  action: #selector(NoteController.biggerText(_:)),  keyEquivalent: "=")
    editMenu.addItem(withTitle: "Smaller Text", action: #selector(NoteController.smallerText(_:)), keyEquivalent: "-")
    editMenu.addItem(.separator())
    editMenu.addItem(withTitle: "Checklist", action: #selector(NoteController.toggleChecklist(_:)), keyEquivalent: "L")
    editMenu.addItem(withTitle: "Mark Done", action: #selector(NoteController.toggleDone(_:)),      keyEquivalent: "D")
    editMenu.addItem(.separator())
    editMenu.addItem(withTitle: "Delete Note…", action: #selector(NoteController.deleteFromMenu(_:)), keyEquivalent: "d")
    editMenu.addItem(withTitle: "Close", action: #selector(NoteController.closeFromMenu(_:)), keyEquivalent: "w")
    editItem.submenu = editMenu
    menu.addItem(editItem)

    return menu
}

// Kill the system's double-space → period substitution app-wide: the
// per-view text-replacement flag doesn't cover it on every macOS build, and
// an app-domain default beats the global System Settings pref.
UserDefaults.standard.set(false, forKey: "NSAutomaticPeriodSubstitutionEnabled")
UserDefaults.standard.set(false, forKey: "NSAutomaticDashSubstitutionEnabled")

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // menu-bar icon only, no Dock tile
let delegate = AppDelegate()
app.delegate = delegate
app.mainMenu = makeMainMenu()

// Cmd+T / Cmd+S / Cmd+W. A menu key equivalent only fires when some object
// in the responder chain implements it. The text view is first responder
// and doesn't, so Cmd+S never reached the note. Handle the chord here,
// before the text view sees it. Exact Command: Shift/Option/Control are a
// different shortcut. A held key and the delete confirm don't fire it.
NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
    let flags = event.modifierFlags
    guard flags.contains(.command),
          !flags.contains(.shift), !flags.contains(.option), !flags.contains(.control),
          !event.isARepeat, NSApp.modalWindow == nil else { return event }
    switch event.charactersIgnoringModifiers?.lowercased() {
    case "t":
        NSApp.sendAction(#selector(AppDelegate.newNote(_:)), to: nil, from: nil)
        return nil
    case "s":
        guard let note = NSApp.keyWindow?.delegate as? NoteController else { return event }
        note.toggleSidebar(nil)
        return nil
    case "w":
        guard let note = NSApp.keyWindow?.delegate as? NoteController else { return event }
        note.closeFromMenu(nil)
        return nil
    default:
        return event
    }
}

app.run()
