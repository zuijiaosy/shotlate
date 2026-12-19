import AppKit
import Carbon.HIToolbox
import CoreImage
import ShotlateCore
import SwiftUI
import UniformTypeIdentifiers

/// Scripted behaviour checks that need AppKit (windows, pasteboard, rendering) and so can't live in ShotlateCore's tests.
/// Each check prints PASS/FAIL lines and the process exits non-zero if any expectation failed.
///
///   Shotlate --check <name|all> [output-directory]
enum FeatureChecks {
    @MainActor private static var failures = 0
    @MainActor static var outputDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shotlate-checks")

    @MainActor static func expect(_ condition: Bool, _ message: String) {
        print(condition ? "PASS  \(message)" : "FAIL  \(message)")
        if !condition { failures += 1 }
    }

    @MainActor static let checks: [(String, @MainActor () async -> Void)] = [
        ("single-instance", singleInstance),
        ("pins-hide", pinsHide),
        ("pin-keys", pinKeys),
        ("pin-clipboard", pinClipboard),
        ("countdown", countdown),
        ("capture-finish", captureFinish),
        ("tool-colors", toolColors),
        ("mosaic", mosaic),
        ("item-styles", itemStyles),
        ("number-caption", numberCaption),
        ("scan-code", scanCode),
        ("pin-annotate", pinAnnotate),
        ("hotkeys", hotkeys),
        ("status-menu", statusMenu),
        ("magnifier", magnifierTool),
        ("loupe", loupe),
        ("pin-translate", pinTranslate),
        ("pin-text", pinText),
        ("toolbar-placement", toolbarPlacement),
        ("toolbar-keys", toolbarKeys),
        ("ocr", ocr),
        ("scroll-result-keys", scrollResultKeys),
        ("gif", gifRecording),
        ("gif-result-keys", gifResultKeys),
        ("secret-file", secretFile),
        ("updater", updater),
    ]

    @MainActor
    static func run(_ name: String, output: URL?) async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        // Start from default preferences so one run's choices (colors, dashes, ratios) can't leak into the next.
        // Only when running unbundled from .build: then the domain is the executable's, never the app's.
        if Bundle.main.bundleIdentifier == nil {
            UserDefaults.standard.removePersistentDomain(forName: ProcessInfo.processInfo.processName)
        }
        if let output { outputDirectory = output }
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let selected = name == "all" ? checks : checks.filter { $0.0 == name }
        guard !selected.isEmpty else {
            print("unknown check \(name); available: \(checks.map(\.0).joined(separator: ", "))")
            return 2
        }
        for (checkName, body) in selected {
            print("== \(checkName)")
            await body()
        }
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }

    /// A small solid-color image, `size` in points at 2x.
    static func sampleRep(_ size: CGSize = CGSize(width: 120, height: 80), color: NSColor = .systemTeal) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        CGRect(origin: .zero, size: size).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    @MainActor static func write(_ rep: NSBitmapImageRep, _ name: String) {
        try? rep.representation(using: .png, properties: [:])?.write(to: outputDirectory.appendingPathComponent(name))
    }

    // MARK: - Checks

    @MainActor static func singleInstance() async {
        let url = outputDirectory.appendingPathComponent("instance-\(UUID().uuidString).lock")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            guard let first = try lockMenuBarInstance(at: url) else { return expect(false, "the first copy can start") }
            let duplicate = try lockMenuBarInstance(at: url)
            expect(duplicate == nil, "two copies cannot both register the screenshot shortcut")
            try first.close()
            let reopened = try lockMenuBarInstance(at: url)
            expect(reopened != nil, "relaunch works even though the lock file still exists")
            try reopened?.close()
        } catch {
            expect(false, "instance lock: \(error.localizedDescription)")
        }
    }

    @MainActor static func pinsHide() async {
        let manager = PinManager.shared
        let a = manager.pin(sampleRep(), frame: CGRect(x: -4000, y: -4000, width: 120, height: 80))
        let b = manager.pin(sampleRep(), frame: CGRect(x: -3800, y: -4000, width: 120, height: 80))
        expect(a.isVisible && b.isVisible, "new pins are visible")
        manager.toggleHidden()
        expect(manager.isHidingAll && !a.isVisible && !b.isVisible, "toggle hides every pin")
        manager.toggleHidden()
        expect(!manager.isHidingAll && a.isVisible && b.isVisible, "toggle again shows them")
        manager.toggleHidden()
        let c = manager.pin(sampleRep(), frame: CGRect(x: -3600, y: -4000, width: 120, height: 80))
        expect(!manager.isHidingAll && a.isVisible && c.isVisible, "a new pin while hidden brings the others back")
        manager.closeAll()
        expect(!manager.hasPins, "close all empties the list")
    }

    @MainActor static func key(_ window: NSWindow, _ chars: String, code: UInt16, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: chars,
                                     charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        window.keyDown(with: event)
    }

    @MainActor static func pinKeys() async {
        let manager = PinManager.shared
        let pin = manager.pin(sampleRep(CGSize(width: 120, height: 80)), frame: CGRect(x: -4000, y: -4000, width: 120, height: 80))
        key(pin, "=", code: 24)
        expect(abs(pin.zoom - 1.1) < 0.001, "= zooms in (zoom \(pin.zoom))")
        key(pin, "-", code: 27)
        expect(abs(pin.zoom - 1) < 0.001, "- zooms out")
        key(pin, "0", code: 29)
        pin.setZoom(2)
        key(pin, "0", code: 29)
        expect(abs(pin.zoom - 1) < 0.001, "0 goes back to 100%")
        key(pin, "\u{1b}", code: 53)
        expect(!manager.pins.contains { $0 === pin }, "Esc closes the pin")
    }

    @MainActor static func pinClipboard() async {
        let manager = PinManager.shared
        let pb = NSPasteboard(name: NSPasteboard.Name("app.shotlate.check"))
        func pinned(_ fill: () -> Void) -> [PinWindow] {
            pb.clearContents()
            fill()
            let before = manager.pins.count
            manager.pinClipboard(pb)
            return Array(manager.pins.dropFirst(before))
        }
        func pixel(_ pin: PinWindow, _ x: Int, _ y: Int) -> NSColor? { pin.rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) }

        let dir = outputDirectory.appendingPathComponent("files", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let a = dir.appendingPathComponent("a.png"), b = dir.appendingPathComponent("b.png"), txt = dir.appendingPathComponent("notes.txt")
        try? sampleRep(color: .systemRed).representation(using: .png, properties: [:])?.write(to: a)
        try? sampleRep(color: .systemBlue).representation(using: .png, properties: [:])?.write(to: b)
        try? "hello".write(to: txt, atomically: true, encoding: .utf8)
        let images = pinned { pb.writeObjects([a as NSURL, b as NSURL]) }
        expect(images.count == 2, "two copied image files become two pins")
        if let c = images.first.flatMap({ pixel($0, 20, 20) }) {
            expect(c.redComponent > 0.8 && c.blueComponent < 0.4, "the pin shows the file's image (\(c))")
        }
        let picture = NSImage(size: CGSize(width: 60, height: 40))
        picture.addRepresentation(sampleRep(CGSize(width: 60, height: 40)))
        let bitmap = pinned { pb.writeObjects([picture]) }
        expect(bitmap.count == 1 && bitmap[0].rep.size == CGSize(width: 60, height: 40), "copied image data becomes a pin")
        let text = pinned { pb.setString("#FF8000", forType: .string) }
        expect(text.isEmpty, "text is not pinned")
        let paths = pinned { pb.writeObjects([txt as NSURL]) }
        expect(paths.isEmpty, "a non-image file is not pinned")

        let empty = pinned { }
        expect(empty.isEmpty, "empty clipboard pins nothing")
        manager.closeAll()
    }

    @MainActor static func toolbarPlacement() async {
        func chrome(_ h: CaptureHarness) -> (ToolbarView, StyleBarView) {
            (h.view.subviews.compactMap { $0 as? ToolbarView }.first!, h.view.subviews.compactMap { $0 as? StyleBarView }.first!)
        }
        let size = CGSize(width: 1200, height: 860)

        var h = CaptureHarness(size: size)
        h.select(CGRect(x: 100, y: 100, width: 600, height: 300))
        var (bar, style) = chrome(h)
        expect(!bar.isVertical && bar.frame.minY >= 400, "room below: the toolbar is a row under the selection")
        let card = bar.hoverCard
        expect(card.isHidden, "no hover card until the pointer is on a button")
        bar.toolButtons[.mosaic]?.onHover?(true)
        try? await Task.sleep(for: .milliseconds(300))
        expect(card.isHidden, "no card while the pointer is only passing over")
        try? await Task.sleep(for: .milliseconds(300))
        let mosaic = bar.toolButtons[.mosaic]!.convert(bar.toolButtons[.mosaic]!.bounds, to: h.view)
        expect(!card.isHidden && card.frame.maxY <= bar.frame.minY && abs(card.frame.midX - mosaic.midX) < 1,
               "hovering a button shows its card above it (\(card.frame))")
        h.screenshot().map { write($0, "toolbar-hover.png") }
        bar.toolButtons[.mosaic]?.onHover?(false)
        expect(!card.isHidden, "leaving the button leaves time to reach the card")
        bar.toolButtons[.arrow]?.onHover?(true)
        let arrow = bar.toolButtons[.arrow]!.convert(bar.toolButtons[.arrow]!.bounds, to: h.view)
        expect(!card.isHidden && abs(card.frame.midX - arrow.midX) < 1, "with a card up, the next button's card shows at once")
        bar.toolButtons[.arrow]?.onHover?(false)
        try? await Task.sleep(for: .milliseconds(600))
        expect(card.isHidden, "and then hides it")
        bar.toolButtons[.rectangle]?.onHover?(true)
        bar.toolButtons[.rectangle]?.onHover?(false)
        try? await Task.sleep(for: .milliseconds(600))
        expect(card.isHidden, "a pointer that leaves before the delay never shows a card")

        h = CaptureHarness(size: size)
        let low = CGRect(x: 100, y: 300, width: 700, height: 540)
        h.select(low)
        h.key("1", code: 18)
        (bar, style) = chrome(h)
        expect(bar.isVertical && bar.frame.minX == low.maxX + 8, "no room below: a column against the right edge (\(bar.frame))")
        expect(bar.frame.maxY <= size.height - 4 && bar.frame.minY >= 4, "the column stays on screen")
        let icon = bar.anchor(for: .rectangle)!.y + bar.frame.minY
        expect(!style.isHidden && style.frame.maxX <= bar.frame.minX && abs(style.frame.midY - icon) < 2,
               "the style bar sits left of the column, level with its tool (\(style.frame))")
        bar.toolButtons[.arrow]?.onHover?(true)
        try? await Task.sleep(for: .milliseconds(600))
        expect(!bar.hoverCard.isHidden && bar.hoverCard.frame.minX >= bar.frame.maxX, "in a column the card goes beside it (\(bar.hoverCard.frame))")
        h.screenshot().map { write($0, "toolbar-right.png") }

        h = CaptureHarness(size: size)
        let wide = CGRect(x: 400, y: 300, width: 790, height: 540)
        h.select(wide)
        h.key("1", code: 18)
        (bar, style) = chrome(h)
        expect(bar.isVertical && bar.frame.maxX == wide.minX - 8, "no room right: the column goes left (\(bar.frame))")
        expect(style.frame.minX >= bar.frame.maxX, "with the style bar right of it")
        h.screenshot().map { write($0, "toolbar-left.png") }

        h = CaptureHarness(size: size)
        h.select(CGRect(x: 2, y: 2, width: 1196, height: 856))
        (bar, style) = chrome(h)
        expect(bar.isVertical && bar.frame.maxX == 1198 - 8, "no room outside: a column inside the right edge (\(bar.frame))")

        // A narrow full-height selection at the right edge: the column goes outside, on its left.
        h = CaptureHarness(size: size)
        h.select(CGRect(x: 1100, y: 2, width: 98, height: 856))
        (bar, style) = chrome(h)
        expect(bar.isVertical && bar.frame.maxX == 1100 - 8, "a narrow selection at the edge gets the column on its left (\(bar.frame))")

        // Back from a column to a row when the selection moves up.
        h = CaptureHarness(size: size)
        h.select(low)
        for _ in 0..<100 { h.key("", code: 126) }
        (bar, style) = chrome(h)
        expect(!bar.isVertical, "moving the selection up turns the column back into a row (\(bar.frame))")
    }

    @MainActor static func toolbarKeys() async {
        ToolbarKeys.reset()
        defer { ToolbarKeys.reset() }
        let h = CaptureHarness()
        h.select(CGRect(x: 100, y: 100, width: 600, height: 200))
        let bar = h.view.subviews.compactMap { $0 as? ToolbarView }.first!
        let card = bar.hoverCard
        let rect = bar.toolButtons[.rectangle]!

        rect.onHover?(true)
        try? await Task.sleep(for: .milliseconds(600))
        rect.onHover?(false)
        card.onHover?(true) // the pointer arrives on the card within the grace time
        try? await Task.sleep(for: .milliseconds(600))
        expect(!card.isHidden, "the card stays while the pointer is on it")

        h.window.makeFirstResponder(h.view)
        let cap = card.subviews.first { $0.layer?.cornerRadius == 4 }!
        let down = NSEvent.mouseEvent(with: .leftMouseDown, location: card.convert(CGPoint(x: cap.frame.midX, y: cap.frame.midY), to: nil),
                                      modifierFlags: [], timestamp: 0, windowNumber: h.window.windowNumber, context: nil,
                                      eventNumber: 0, clickCount: 1, pressure: 1)!
        card.mouseDown(with: down)
        expect(card.isRecording && h.window.firstResponder === card, "clicking the key cap waits for a new key")
        h.screenshot().map { write($0, "toolbar-key-recording.png") }
        h.key("e", code: 14)
        expect(!card.isRecording && ToolbarKeys.key(for: "rectangle") == "e" && h.window.firstResponder === h.view,
               "pressing E makes it the rectangle's key and gives the keyboard back")
        h.key("e", code: 14)
        expect(bar.toolButtons[.rectangle]!.isActive, "E now picks the rectangle")
        h.key("1", code: 18)
        expect(bar.toolButtons[.rectangle]!.isActive, "1 no longer does anything")

        card.startRecording()
        h.key("2", code: 19)
        expect(ToolbarKeys.key(for: "rectangle") == "2" && ToolbarKeys.key(for: "arrow") == "e", "a taken key swaps with its owner")
        h.screenshot().map { write($0, "toolbar-key-swapped.png") }
        card.startRecording()
        h.key("\u{1b}", code: 53)
        expect(!card.isRecording && ToolbarKeys.key(for: "rectangle") == "2", "Esc cancels without changing the key")
        card.startRecording()
        h.key("a", code: 0, flags: .command)
        expect(card.isRecording && ToolbarKeys.key(for: "rectangle") == "2", "keys with ⌘ are refused")
        h.window.makeFirstResponder(h.view)
        expect(!card.isRecording, "clicking elsewhere stops waiting")
    }

    @MainActor static func countdown() async {
        let countdown = Countdown()
        var ticks: [Int] = []
        var fired = false
        let started = Date()
        countdown.start(seconds: 2, tick: { ticks.append($0) }, fire: { fired = true })
        expect(countdown.isRunning && ticks == [2], "starts at the full count")
        while !fired, Date().timeIntervalSince(started) < 4 { try? await Task.sleep(for: .milliseconds(50)) }
        let elapsed = Date().timeIntervalSince(started)
        expect(fired && ticks == [2, 1], "ticks down and fires (ticks \(ticks))")
        expect(elapsed > 1.8 && elapsed < 2.6, "fires after about 2 s (\(String(format: "%.2f", elapsed)) s)")
        expect(!countdown.isRunning, "stops after firing")

        fired = false
        countdown.start(seconds: 1, tick: { _ in }, fire: { fired = true })
        countdown.cancel()
        try? await Task.sleep(for: .milliseconds(1300))
        expect(!fired, "cancel prevents firing")
    }

    /// Left half red, right half blue.
    @MainActor static func splitRep(_ size: CGSize) -> NSBitmapImageRep {
        let rep = sampleRep(size, color: .systemRed)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    @MainActor static func render(_ view: NSView) -> NSBitmapImageRep? {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    @MainActor static func captureFinish() async {
        guard let screen = NSScreen.main, let image = sampleRep().cgImage else { return expect(false, "screen and sample image") }
        let snapshot = ScreenSnapshot(screen: screen, image: image)
        for (name, chars, code, flags) in [("Return", "\r", UInt16(36), NSEvent.ModifierFlags()), ("⌘C", "c", 8, .command)] {
            guard let session = CaptureSession.testing_beginCapture(snapshot),
                  let view = session.testing_views.first, let window = view.window else { return expect(false, "capture starts") }
            defer { if !session.isFinished { session.cancel() } }
            window.setFrameOrigin(CGPoint(x: -8000, y: -8000))
            func mouse(_ type: NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: CGPoint(x: 100, y: 100), modifierFlags: [], timestamp: 0,
                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            view.mouseDown(with: mouse(.leftMouseDown))
            view.mouseUp(with: mouse(.leftMouseUp))
            expect(view.hasSelection && CaptureSession.current === session, "one selection before \(name)")
            let before = NSPasteboard.general.changeCount
            view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, characters: chars,
                                                charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
            expect(NSPasteboard.general.changeCount != before && NSPasteboard.general.data(forType: .png) != nil,
                   "\(name) copies the selection on the first press")
            expect(session.isFinished && CaptureSession.current == nil && window.contentView == nil,
                   "\(name) closes the capture without a second selection")
        }
    }

    @MainActor static func toolColors() async {
        UserDefaults.standard.removeObject(forKey: "style.colors")
        UserDefaults.standard.removeObject(forKey: "style.sizes")
        expect(StyleMemory.color(for: .rectangle).isApproximately(StyleState.palette[0]), "tools start red")

        let h = CaptureHarness()
        h.select(CGRect(x: 40, y: 40, width: 600, height: 360))
        h.key("1", code: 18)
        h.view.testing_applyStyle(.color(StyleState.palette[3]))
        h.view.testing_applyStyle(.size(8))
        h.key("2", code: 19)
        h.view.testing_applyStyle(.color(StyleState.palette[5]))
        h.key("1", code: 18)
        h.drag(CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 200))
        let rect = h.view.testing_items.last
        expect(rect?.color.isApproximately(StyleState.palette[3]) == true && rect?.size == 8, "rectangle keeps its own green and size 8")
        h.key("2", code: 19)
        h.drag(CGPoint(x: 300, y: 100), CGPoint(x: 400, y: 200))
        expect(h.view.testing_items.last?.color.isApproximately(StyleState.palette[5]) == true, "arrow keeps its own purple")
        expect(StyleMemory.color(for: .rectangle).isApproximately(StyleState.palette[3]) && StyleMemory.size(for: .rectangle) == 8,
               "choices are saved for the next launch")

        h.export().map { write($0, "tool-colors.png") }
    }

    @MainActor static func mosaic() async {
        // Read the sRGB bytes directly: colorAt can relabel them as calibrated RGB.
        func pixel(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> [Int] {
            var rgba = [Int](repeating: 0, count: 4)
            rep.getPixel(&rgba, atX: x, y: y)
            return rgba
        }
        func opaque(_ color: NSColor) -> [Int] {
            [color.redComponent, color.greenComponent, color.blueComponent, 1].map { Int(($0 * 255).rounded()) }
        }
        let h = CaptureHarness()
        let selection = CGRect(x: 40, y: 40, width: 600, height: 330)
        h.select(selection)
        h.key("4", code: 21)
        guard let bar = h.view.subviews.compactMap({ $0 as? StyleBarView }).first,
              let stack = bar.subviews.compactMap({ $0 as? NSStackView }).first,
              let original = h.export() else { return expect(false, "mosaic controls and original image") }
        func buttons() -> [ChromeButton] { stack.arrangedSubviews.compactMap { $0 as? ChromeButton } }
        let modes = buttons().prefix(2)
        expect(modes.compactMap(\.toolTip) == ["框选区域", "画笔涂抹"] && modes.first?.isActive == true,
               "area is first and selected by default")
        let swatches = buttons().filter { $0.toolTip == "颜色" }
        guard swatches.count == StyleState.palette.count, buttons().last?.toolTip == "自定义颜色" else {
            return expect(false, "area offers the palette and custom colors")
        }
        swatches[4].performClick(nil)
        let start = CGPoint(x: 80.25, y: 76.25), end = CGPoint(x: 240.75, y: 100.75)
        h.view.mouseDown(with: h.mouse(.leftMouseDown, start))
        h.view.mouseDragged(with: h.mouse(.leftMouseDragged, end))
        let blue = opaque(StyleState.palette[4])
        expect(h.export().map { pixel($0, 200, 96) } == blue, "copying during a drag includes the visible mask")
        h.view.mouseUp(with: h.mouse(.leftMouseUp, end))
        guard case .mosaicRect? = h.view.testing_items.last?.shape, let area = h.export() else {
            return expect(false, "4 draws a rectangular mask")
        }
        h.screenshot().map { write($0, "mosaic-rect.png") }
        // The 2x crop starts at (40, 40) pt. Both fractional edges must round outwards.
        expect((72..<122).allSatisfy { y in (80..<402).allSatisfy { x in pixel(area, x, y) == blue } },
               "every pixel over text and background is the same opaque blue, including the edges")
        expect(pixel(area, 79, 80) == pixel(original, 79, 80)
               && pixel(area, 402, 80) == pixel(original, 402, 80), "pixels outside the mask are unchanged")

        let custom = NSColor(srgbRed: 0.35, green: 0.12, blue: 0.54, alpha: 0.2)
        h.view.testing_applyStyle(.color(custom))
        let ink = opaque(custom)
        func center() -> [Int]? { h.export().map { pixel($0, 200, 96) } }
        expect(center() == ink, "recoloring forces an opaque mask")
        h.key("z", code: 6, flags: .command)
        expect(center() == blue, "undo restores blue")
        h.key("z", code: 6, flags: [.command, .shift])
        expect(center() == ink, "redo restores the custom color")

        modes.last?.performClick(nil)
        expect(buttons().first(where: { $0.toolTip == "画笔涂抹" })?.isActive == true, "switching modes leaves the rectangle intact")
        h.view.testing_applyStyle(.size(24))
        h.drag(CGPoint(x: 110, y: 300), CGPoint(x: 280, y: 300))
        h.click(CGPoint(x: 350, y: 300))
        guard let brush = h.export() else { return expect(false, "brush export") }
        write(brush, "mosaic.png")
        h.screenshot().map { write($0, "mosaic-brush.png") }
        expect(pixel(brush, 140, 520) == ink && pixel(brush, 620, 520) == ink && pixel(brush, 200, 96) == ink,
               "a stroke and a single click use the remembered color without changing the rectangle")
        expect((494...546).allSatisfy { y in (114...646).allSatisfy { x in
            let p = pixel(brush, x, y)
            return p == ink || p == pixel(original, x, y)
        } }, "brush edges never blend with the light or dark background")

        let next = CaptureHarness()
        next.select(selection)
        next.key("5", code: 23)
        next.drag(CGPoint(x: 150, y: 120), CGPoint(x: 182, y: 120))
        guard case let .magnifier(_, target, _)? = next.view.testing_items.last?.shape else { return expect(false, "draws a lens") }
        next.key("4", code: 21)
        next.drag(CGPoint(x: 90, y: 110), CGPoint(x: 220, y: 140))
        guard case .mosaicRect? = next.view.testing_items.last?.shape else { return expect(false, "next capture starts in area mode") }
        expect(next.view.testing_items.last?.color.isApproximately(custom) == true, "a new capture resets the mode but keeps the color")
        let zoomed = next.export().map { pixel($0, Int((target.x - selection.minX) * 2), Int((target.y - selection.minY) * 2)) }
        expect(zoomed == ink, "a magnifier cannot reproduce the hidden pixels")

        // A fractional mask covers the same whole pixels at both scales, even at the rim of a lens.
        let patch = CGRect(x: 65, y: 101, width: 90, height: 18)
        let mask = AnnotationItem(shape: .mosaicRect(patch.insetBy(dx: 0.25, dy: 0.25)), color: custom, size: 24)
        let lens = AnnotationItem(shape: .magnifier(source: CGPoint(x: 120, y: 110), target: CGPoint(x: 270.25, y: 110.5), radius: 30),
                                  color: .red, size: 1)
        func pixels(_ background: NSColor, scale: CGFloat) -> Data? {
            let bounds = CGRect(x: 0, y: 0, width: 360, height: 200)
            let base = NSImage(size: bounds.size, flipped: true) { rect in
                NSColor.white.setFill()
                rect.fill()
                background.setFill()
                patch.fill()
                return true
            }
            let rep = Exporter.render(renderer: ContentRenderer(base: base, bounds: bounds), selection: bounds,
                                      scale: scale, items: [mask, lens], translation: [])
            return rep?.cgImage?.dataProvider?.data as Data?
        }
        for scale: CGFloat in [1, 2] {
            let black = pixels(.black, scale: scale)
            expect(black != nil && black == pixels(.white, scale: scale), "changing only hidden pixels leaves the entire \(scale)x image identical")
        }
    }

    @MainActor static func numberCaption() async {
        let h = CaptureHarness()
        h.select(CGRect(x: 20, y: 20, width: 760, height: 460))
        func type(_ text: String) {
            (h.window.firstResponder as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        func texts() -> [String] { h.view.testing_items.compactMap { if case let .text(t, _, _) = $0.shape { t } else { nil } } }
        func numbers() -> [CGPoint] { h.view.testing_items.compactMap { if case let .number(c) = $0.shape { c } else { nil } } }

        h.key("7", code: 26)
        h.click(CGPoint(x: 100, y: 100))
        expect(numbers().count == 1 && h.window.firstResponder is NSTextView, "placing a number starts typing its caption")
        type("第一步")
        h.click(CGPoint(x: 100, y: 200))
        expect(texts() == ["第一步"] && numbers().count == 2, "the next click keeps the caption and places number 2")
        if let caption = h.view.testing_items.first(where: { if case .text = $0.shape { true } else { false } }) {
            expect(caption.bounds.minX > 100 && abs(caption.bounds.midY - 100) < 16, "the caption sits right of its number (\(caption.bounds))")
        }
        h.screenshot().map { write($0, "number-caption.png") }
        h.key("\u{1b}", code: 53)
        expect(texts() == ["第一步"] && h.window.firstResponder === h.view, "Esc with nothing typed leaves just the number")
        h.key("", code: 51)
        expect(numbers().count == 1, "which is selected, so Delete removes it")
    }

    @MainActor static func itemStyles() async {
        UserDefaults.standard.removeObject(forKey: "style.options")
        for tool in Tool.allCases { StyleMemory.setColor(StyleState.palette[0], for: tool) }
        StyleMemory.sizes = [:]
        let h = CaptureHarness()
        h.select(CGRect(x: 20, y: 20, width: 760, height: 460))
        func option(_ change: @escaping (inout ItemStyle) -> Void) { h.view.testing_applyStyle(.options(change)) }

        h.key("1", code: 18)
        option { $0.dash = .dashed }
        option { $0.rounded = true }
        h.drag(CGPoint(x: 60, y: 60), CGPoint(x: 260, y: 160))
        // Esc first each time: an option change applies to the selected annotation, and the last one drawn is selected.
        h.key("\u{1b}", code: 53)
        h.key("2", code: 19)
        option { $0.arrowHead = .open }
        h.drag(CGPoint(x: 300, y: 160), CGPoint(x: 450, y: 70))
        h.key("\u{1b}", code: 53)
        option { $0.arrowHead = .double }
        h.drag(CGPoint(x: 480, y: 120), CGPoint(x: 700, y: 120))
        h.key("\u{1b}", code: 53)
        h.key("3", code: 20)
        option { $0.dash = .dotted }
        h.drag(CGPoint(x: 60, y: 220), CGPoint(x: 400, y: 220))
        h.key("\u{1b}", code: 53)
        h.key("6", code: 22)
        option { $0.text = .background }
        h.click(CGPoint(x: 460, y: 200))
        (h.window.firstResponder as? NSTextView)?.insertText("底色文字", replacementRange: NSRange(location: NSNotFound, length: 0))
        h.key("\u{1b}", code: 53)
        h.key("\u{1b}", code: 53)
        option { $0.text = .outline }
        h.click(CGPoint(x: 460, y: 330))
        (h.window.firstResponder as? NSTextView)?.insertText("描边文字", replacementRange: NSRange(location: NSNotFound, length: 0))
        h.key("\u{1b}", code: 53)

        let items = h.view.testing_items
        expect(items.count == 6, "six styled annotations (\(items.count))")
        expect(items[0].style.dash == .dashed && items[0].style.rounded, "rectangle is dashed and rounded")
        expect(items[1].style.arrowHead == .open && items[2].style.arrowHead == .double, "arrow heads are remembered per new arrow")
        expect(items[4].style.text == .background && items[5].style.text == .outline, "text decorations applied")
        expect(StyleMemory.style(for: .rectangle).dash == .dashed && StyleMemory.style(for: .text).text == .outline, "options are remembered per tool")

        h.key("\u{1b}", code: 53)
        h.key("\u{1b}", code: 53)
        h.key("2", code: 19)
        h.screenshot().map { write($0, "item-styles-bar.png") }
        guard let rep = h.export() else { return expect(false, "export") }
        write(rep, "item-styles.png")
        func out(_ x: CGFloat, _ y: CGFloat) -> NSColor { rep.color(atPoint: CGPoint(x: x - 20, y: y - 20))! }
        func red(_ c: NSColor) -> Bool { c.redComponent > 0.8 && c.greenComponent < 0.45 }
        let edge = (0..<60).map { out(100 + CGFloat($0), 60) }
        expect(edge.contains(where: red) && edge.contains(where: { !red($0) }), "dashed edge has both ink and gaps")
        expect(!red(out(61, 61)), "rounded rectangle leaves the sharp corner empty")
        expect(red(out(486, 120)), "double arrow has a head at the start too")
        // Inside the background pill, between glyphs.
        let text = items[4]
        expect(red(out(text.bounds.minX + 2, text.bounds.midY)), "text background is filled with the color")
    }

    @MainActor static func scanCode() async {
        func qr(_ text: String) -> CIImage {
            let filter = CIFilter(name: "CIQRCodeGenerator")!
            filter.setValue(Data(text.utf8), forKey: "inputMessage")
            return filter.outputImage!.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        }
        // Two codes placed on a big light "screen", like a web page with a QR code on it.
        let size = CGSize(width: 1600, height: 1000)
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.95, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        let ci = CIContext()
        ctx.draw(ci.createCGImage(qr("https://shotlate.example/app"), from: qr("https://shotlate.example/app").extent)!, in: CGRect(x: 200, y: 300, width: 264, height: 264))
        ctx.draw(ci.createCGImage(qr("WIFI:S:Office;P:12345678;;"), from: qr("WIFI:S:Office;P:12345678;;").extent)!, in: CGRect(x: 1000, y: 500, width: 296, height: 296))
        let screen = ctx.makeImage()!
        let codes = await CodeScanner.scan([screen, screen])
        expect(codes.count == 2 && codes.contains("https://shotlate.example/app") && codes.contains("WIFI:S:Office;P:12345678;;"),
               "finds both codes on the screen, without duplicates across screens (\(codes))")
        let blank = sampleRep(CGSize(width: 400, height: 300), color: .white).cgImage!
        let none = await CodeScanner.scan([blank])
        expect(none.isEmpty, "a screen without codes finds nothing")
    }

    @MainActor static func pinAnnotate() async {
        let screen = CGRect(x: -4100, y: -4100, width: 800, height: 600)
        let pin = PinManager.shared.pin(sampleRep(CGSize(width: 200, height: 100), color: .white), frame: CGRect(x: -4000, y: -4000, width: 200, height: 100))
        pin.setZoom(1.5, anchor: CGPoint(x: -4000, y: -3900), flash: false)
        let zoomedFrame = pin.frame
        // Schedule a reply for the old image. The edit completes before the main actor runs it.
        pin.translateUsesDefault = false
        pin.translate = { $0 }
        pin.toggleTranslation()
        guard let session = CaptureSession.beginPinEdit(pin, in: screen) else { return expect(false, "pin editing starts") }
        let view = session.testing_views[0]
        expect(!pin.isVisible, "the pin hides while its copy is being edited")
        let local = view.testing_selection ?? .zero
        expect(local.size == CGSize(width: 200, height: 100), "editing happens at 100% (\(local))")
        StyleMemory.setColor(StyleState.palette[0], for: .rectangle)
        StyleMemory.setStyle(ItemStyle(), for: .rectangle) // earlier checks may have left it dashed
        StyleMemory.sizes[.rectangle] = 4
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        func key(_ chars: String, _ code: UInt16) {
            view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                                characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
        }
        key("1", 18)
        view.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: local.minX + 20, y: local.minY + 20)))
        view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: local.minX + 120, y: local.minY + 70)))
        view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: local.minX + 120, y: local.minY + 70)))
        key("4", 21)
        view.testing_applyStyle(.color(.black))
        let end = CGPoint(x: local.minX + 100, y: local.minY + 60)
        view.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: local.minX + 40, y: local.minY + 30)))
        view.mouseDragged(with: mouse(.leftMouseDragged, end))
        view.mouseUp(with: mouse(.leftMouseUp, end))
        let oldRep = pin.rep
        key("\r", 36)
        for _ in 0..<100 where pin.isTranslating { try? await Task.sleep(for: .milliseconds(10)) }
        expect(!pin.isTranslating && !pin.showsTranslation && pin.rep.color(atPoint: CGPoint(x: 70, y: 45))?.isApproximately(.black) == true,
               "a late translation cannot overwrite a redacted pin")
        expect(session.isFinished && pin.isVisible, "Return finishes and shows the pin again")
        expect(pin.rep !== oldRep && pin.rep.size == CGSize(width: 200, height: 100), "the pin now has the annotated image at full size")
        let c = pin.rep.color(atPoint: CGPoint(x: 20, y: 45))!
        expect(c.redComponent > 0.8 && c.greenComponent < 0.4, "the rectangle is baked into the pin (\(c))")
        expect(abs(pin.zoom - 1.5) < 0.001 && abs(pin.frame.minX - zoomedFrame.minX) < 0.5 && abs(pin.frame.maxY - zoomedFrame.maxY) < 0.5,
               "the pin is back at 150% in the same place")
        write(pin.rep, "pin-annotated.png")

        // Esc throws edits away.
        let before = pin.rep
        guard let second = CaptureSession.beginPinEdit(pin, in: screen) else { return expect(false, "second edit") }
        let v2 = second.testing_views[0]
        v2.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                          characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!)
        expect(second.isFinished && pin.rep === before && pin.isVisible, "Esc leaves the pin unchanged")
        PinManager.shared.closeAll()
    }

    @MainActor static func statusMenu() async {
        var fired: [String] = []
        let menu = StatusMenu(actions: .init(
            capture: { fired.append("capture") }, delayedCapture: { fired.append("delay \($0)") },
            cancelDelay: { fired.append("cancel") }, scan: { fired.append("scan") }, pinClipboard: { fired.append("pin") },
            togglePins: { fired.append("toggle") }, closePins: { fired.append("close") }, openSettings: { fired.append("settings") },
            openShortcutSettings: { fired.append("shortcuts") }, update: { fired.append("update") }))
        let base = ["截图", "延时截图", "扫描二维码", "从剪贴板贴图", "—", "设置…\t,", "退出 Shotlate\tq"]
        expect(menu.visibleRows == base, "the everyday menu is six rows: four actions, then settings and quit")

        menu.setShortcut(.default, registered: true, for: .capture)
        menu.setShortcut(.defaultPinClipboard, registered: true, for: .pinClipboard)
        let captureRow = menu.menu.items.first { $0.title == "截图" }
        expect(captureRow?.keyEquivalent == "a" && captureRow?.keyEquivalentModifierMask == [.option],
               "a global shortcut shows in the menu's shortcut column, not in the title")

        menu.refresh(.init(hasPins: true))
        expect(menu.visibleRows.contains("隐藏全部贴图") && menu.visibleRows.contains("关闭全部贴图"), "pin management appears once there are pins")
        menu.refresh(.init(hasPins: true, pinsHidden: true))
        expect(menu.visibleRows.contains("显示全部贴图"), "and offers to show them while they are hidden")
        menu.refresh(.init(countingDown: true))
        expect(menu.visibleRows.contains("取消延时截图") && !menu.visibleRows.contains("延时截图"), "a countdown swaps 延时截图 for 取消延时截图")
        menu.refresh(.init(pendingVersion: "9.9.9"))
        expect(menu.visibleRows.prefix(2) == ["更新到 9.9.9…", "—"], "an update waiting to install sits at the top")

        menu.setShortcut(.defaultPinClipboard, registered: false, for: .pinClipboard)
        menu.refresh(.init())
        expect(menu.visibleRows.first == "快捷键 ⌥⇧V 已被占用…" && menu.visibleRows.contains("从剪贴板贴图"),
               "a shortcut another app holds is flagged at the top, and its row drops the shortcut")
        menu.setShortcut(.defaultPinClipboard, registered: true, for: .pinClipboard)
        menu.refresh(.init())
        expect(menu.visibleRows.first == "截图\ta", "the notice goes away once the shortcut registers")

        for title in ["截图", "扫描二维码", "从剪贴板贴图", "设置…"] {
            if let index = menu.menu.items.firstIndex(where: { $0.title == title }) { menu.menu.performActionForItem(at: index) }
        }
        if let delay = menu.menu.items.first(where: { $0.title == "延时截图" })?.submenu { delay.performActionForItem(at: 1) }
        expect(fired == ["capture", "scan", "pin", "settings", "delay 5"], "each row runs its action")

        // The menu-bar mark: crisp strokes, and the reticle's centre stays open so it can't read as "+".
        let glyph = BrandGlyph.image()
        expect(glyph.isTemplate && glyph.size == NSSize(width: 18, height: 18), "the menu-bar icon is an 18 pt template image")
        for scale in [1, 2] {
            let px = 18 * scale
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            // Drawn straight into the target pixels, as the menu bar does: white glyph on a blue bar.
            let bounds = NSRect(x: 0, y: 0, width: px, height: px)
            glyph.draw(in: bounds)
            NSColor.white.setFill()
            bounds.fill(using: .sourceIn)
            NSColor(srgbRed: 0.18, green: 0.39, blue: 0.75, alpha: 1).setFill()
            bounds.fill(using: .destinationOver)
            NSGraphicsContext.restoreGraphicsState()
            let centre = rep.colorAt(x: 13 * scale, y: 13 * scale)!.blueComponent - rep.colorAt(x: 13 * scale, y: 13 * scale)!.redComponent
            let stroke = rep.colorAt(x: 3 * scale, y: 5 * scale)!
            expect(centre > 0.4 && stroke.redComponent > 0.9, "at \(scale)x the corners are solid and the reticle's centre is open")
            write(rep, "menubar-icon@\(scale)x.png")
        }
    }

    @MainActor static func hotkeys() async {
        let center = HotKeyCenter.shared
        center.unregisterAll()
        // An unusual combination so it is free: ⌃⌥⇧⌘ + F13.
        let shortcut = Shortcut(keyCode: 105, carbonModifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey), keyLabel: "F13")
        var fired = 0
        let ok = center.register(.scanCode, shortcut: shortcut) { fired += 1 }
        expect(ok && center.registeredCount == 1, "a shortcut registers with the system")
        center.testing_fire(HotKeyCenter.Action.scanCode.rawValue)
        expect(fired == 1, "it runs its action")
        center.register(.scanCode, shortcut: nil) { fired += 1 }
        expect(center.registeredCount == 0, "a cleared shortcut is released")
        center.unregisterAll()

        // Settings take effect as they change; there is no save button.
        let model = SettingsModel(loadSecrets: false)
        var notified = 0
        let token = NotificationCenter.default.addObserver(forName: Settings.didChange, object: nil, queue: nil) { _ in notified += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        model.imageFormat = .jpeg
        expect(Settings.shared.imageFormat == .jpeg, "changing the format saves it at once")
        model.imageFormat = .png
        model.targetLanguage = "English"
        expect(Settings.shared.targetLanguage == "English", "so does the target language")
        model.targetLanguage = "简体中文"
        model.scanCodeShortcut = shortcut
        expect(Settings.shared.scanCodeShortcut == shortcut && notified == 1, "a new global shortcut is saved and re-registered")
        model.scanCodeShortcut = nil
        center.unregisterAll()

        // System translation is the default on macOS 26+ (Bilibili before) and needs no key; the LLM is one pick away.
        let defaultEngine: TranslationEngine = SystemTranslator.isSupported ? .system : .bilibili
        expect(model.engine == defaultEngine && Settings.shared.translationConfig.engine == defaultEngine, "translation starts on \(defaultEngine.rawValue), without an API key")
        expect(!Settings.shared.translationConfig.clientKey.isEmpty && Settings.shared.clientKey == Settings.shared.clientKey, "the free engine gets a stable per-install client key")
        model.engine = .llm
        expect(Settings.shared.engine == .llm, "picking the LLM engine saves at once")
        for engine in TranslationEngine.allCases where engine.isAvailable {
            model.engine = engine
            // The language-pack row fills in asynchronously; give it a moment so the screenshot shows it.
            let deadline = Date().addingTimeInterval(3)
            while engine == .system, model.systemPackInstalled == nil, Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
            let hosting = NSHostingView(rootView: SettingsView(model: model, pane: .translate))
            hosting.frame = CGRect(x: 0, y: 0, width: 680, height: 460)
            let window = NSWindow(contentRect: CGRect(x: -8000, y: -8000, width: 680, height: 460), styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                write(rep, "settings-translate-\(engine.rawValue).png")
            }
        }
        model.engine = defaultEngine

        // Every pane, rendered offscreen for a look (without reading the API key).
        for pane in SettingsPane.allCases {
            let hosting = NSHostingView(rootView: SettingsView(model: model, pane: pane))
            hosting.frame = CGRect(x: 0, y: 0, width: 680, height: 460)
            let window = NSWindow(contentRect: CGRect(x: -8000, y: -8000, width: 680, height: 460), styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                write(rep, "settings-\(pane.rawValue).png")
            }
        }
    }

    @MainActor static func magnifierTool() async {
        StyleMemory.setColor(StyleState.palette[0], for: .magnifier)
        let h = CaptureHarness()
        h.select(CGRect(x: 40, y: 40, width: 700, height: 400))
        h.key("5", code: 23)
        let source = CGPoint(x: 110, y: 88)
        h.drag(source, CGPoint(x: 134, y: 88))
        guard case let .magnifier(s0, target, radius)? = h.view.testing_items.last?.shape else { return expect(false, "draws a magnifier") }
        expect(s0 == source && abs(radius - 24) < 0.5 && target.x > source.x + radius, "circle where dragged, lens beside it (\(target))")
        guard let rep = h.export() else { return expect(false, "export") }
        write(rep, "magnifier.png")
        // Every probe near the source (skipping the ring) must look the same inside the lens, at twice the offset.
        var matches = 0, total = 0
        for dx in stride(from: -14, through: 14, by: 2) {
            for dy in stride(from: -8, through: 8, by: 2) {
                let q = CGPoint(x: source.x + CGFloat(dx), y: source.y + CGFloat(dy))
                guard let original = h.original(q) else { continue }
                let lensPoint = CGPoint(x: target.x + CGFloat(dx) * 2 - 40, y: target.y + CGFloat(dy) * 2 - 40)
                guard let shown = rep.color(atPoint: lensPoint) else { continue }
                total += 1
                if abs(original.brightnessComponent - shown.brightnessComponent) < 0.2 { matches += 1 }
            }
        }
        // Anti-aliased glyph edges don't land on exactly doubled points, so allow some disagreement there.
        expect(total > 100 && Double(matches) / Double(total) > 0.8, "the lens shows the source area at 2× (\(matches)/\(total))")
        // Drag the lens elsewhere by its handle.
        h.drag(target, CGPoint(x: target.x + 60, y: target.y + 150))
        if case let .magnifier(_, moved, _)? = h.view.testing_items.last?.shape {
            expect(abs(moved.y - target.y - 150) < 0.5, "the lens can be moved on its own")
        }
        h.screenshot().map { write($0, "magnifier-overlay.png") }
    }

    @MainActor static func loupe() async {
        let h = CaptureHarness()
        h.view.mouseMoved(with: h.mouse(.mouseMoved, CGPoint(x: 70, y: 70)))
        expect(h.view.testing_magnifierVisible, "the loupe follows the pointer while choosing")
        expect(h.view.testing_magnifier.colorString == "#FFFFFF", "it samples the pixel under the pointer (\(h.view.testing_magnifier.colorString))")
        NSPasteboard.general.clearContents()
        h.key("c", code: 8)
        expect(NSPasteboard.general.string(forType: .string) == "#FFFFFF", "C copies the color")
        let shift = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: 0, context: nil,
                                     characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56)!
        h.view.flagsChanged(with: shift)
        expect(h.view.testing_magnifier.colorString == "255, 255, 255", "⇧ switches to RGB")
        let release = NSEvent.keyEvent(with: .flagsChanged, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                       characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 56)!
        h.view.flagsChanged(with: release)
        h.view.flagsChanged(with: shift)
        h.view.flagsChanged(with: release)
        expect(h.view.testing_magnifier.colorString == "#FFFFFF", "and back to HEX")
    }

    @MainActor static func pinTranslate() async {
        let engine = Settings.shared.engine
        defer { Settings.shared.engine = engine }
        Settings.shared.engine = .free
        let h = CaptureHarness(lines: ["Settings", "Automatically check for updates", "Save screenshots to Pictures"])
        h.select(CGRect(x: 60, y: 60, width: 420, height: 110))
        guard let rep = h.export() else { return expect(false, "export") }
        let pin = PinManager.shared.pin(rep, frame: CGRect(origin: CGPoint(x: -4000, y: -4000), size: rep.size))
        var sent: [String] = []
        pin.translate = { rep in
            try await ImageTranslator.translate(rep) { items in
                sent = items.map(\.text)
                return Dictionary(uniqueKeysWithValues: items.map { ($0.id, "译文\($0.id)：检查更新") })
            }
        }
        let original = pin.rep
        if Settings.shared.apiKey.isEmpty {
            Settings.shared.engine = .llm
            key(pin, "y", code: 16)
            expect(sent.isEmpty && !pin.showsTranslation, "the LLM engine still requires an API key")
            Settings.shared.engine = .free
        }
        key(pin, "y", code: 16)
        for _ in 0..<400 where !pin.showsTranslation { try? await Task.sleep(for: .milliseconds(100)) }
        expect(pin.showsTranslation && pin.rep !== original, "Y translates the pin in place")
        expect(sent.contains { $0.contains("Automatically check for updates") }, "the pin's text was sent for translation (\(sent))")
        expect(pin.rep.size == original.size && pin.frame.size == original.size, "the translated pin keeps its size")
        write(pin.rep, "pin-translated.png")
        key(pin, "y", code: 16)
        expect(!pin.showsTranslation && pin.rep === original, "Y again shows the original")
        key(pin, "y", code: 16)
        expect(pin.showsTranslation, "and back to the translation without translating again")
        PinManager.shared.closeAll()
    }

    @MainActor static func secretFile() async {
        let name = "check-secret"
        defer { SecretFile.write("", name) }
        SecretFile.write("sk-first", name)
        SecretFile.write("sk-second", name)
        expect(SecretFile.read(name) == "sk-second", "the saved key reads back")
        let path = SecretFile.directory.appendingPathComponent(name).path
        let mode = (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int) ?? 0
        expect(mode == 0o600, "only the user can read it (mode \(String(mode, radix: 8)))")
        SecretFile.write("", name)
        expect(SecretFile.read(name) == nil, "an empty key removes the file")
    }

    @MainActor static func ocr() async {
        let h = CaptureHarness(lines: ["Settings", "Automatically check for updates", "识别截图里的文字"])
        h.select(CGRect(x: 60, y: 60, width: 420, height: 110))
        NSPasteboard.general.clearContents()
        h.key("x", code: 7)
        for _ in 0..<300 where h.view.testing_ocrText == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let text = h.view.testing_ocrText else { return expect(false, "X shows the recognized text") }
        expect(text.contains("Automatically check for updates") && text.contains("截图"), "X recognizes the text (\(text.debugDescription))")
        expect(NSPasteboard.general.string(forType: .string) == nil, "without copying it by itself")
        let panel = h.view.subviews.compactMap { $0 as? OCRPanelView }.first!
        panel.textView.string = text + "（已修改）"
        h.screenshot().map { write($0, "ocr.png") }
        h.key("c", code: 8)
        expect(NSPasteboard.general.string(forType: .string) == text + "（已修改）", "C copies the edited text")
        expect(h.view.testing_ocrText == nil && h.view.testing_selection != nil, "and closes the panel, keeping the selection")

        h.key("x", code: 7)
        for _ in 0..<300 where h.view.testing_ocrText == nil { try? await Task.sleep(for: .milliseconds(100)) }
        h.key("\u{1b}", code: 53)
        expect(h.view.testing_ocrText == nil && h.view.testing_selection != nil, "Esc closes the panel first, keeping the selection")

        h.key("4", code: 21)
        h.drag(CGPoint(x: 74, y: 104), CGPoint(x: 390, y: 130))
        h.key("x", code: 7)
        for _ in 0..<300 where h.view.testing_ocrText == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let masked = h.view.testing_ocrText else { return expect(false, "OCR still sees the unmasked lines") }
        expect(masked.contains("Settings") && !masked.contains("Automatically") && !masked.contains("updates"),
               "OCR uses the masked image even when the same selection was recognized earlier")
        h.screenshot().map { write($0, "mosaic-ocr.png") }
        h.view.undo(nil)
        expect(h.view.testing_ocrText == nil, "changing the mask closes the stale OCR panel")
    }

    @MainActor static func scrollResultKeys() async {
        guard let screen = NSScreen.main, let image = sampleRep().cgImage else { return expect(false, "screen and sample image") }
        func open() -> ScrollResultWindow? {
            ScrollResultWindow.show(image: image, scale: 2, on: screen)
            return ScrollResultWindow.testing_open.last
        }

        NSPasteboard.general.clearContents()
        guard let w1 = open() else { return expect(false, "result window opens") }
        key(w1, "c", code: 8)
        expect(NSPasteboard.general.data(forType: .png) != nil || NSPasteboard.general.data(forType: .tiff) != nil, "C copies the long screenshot")
        expect(!w1.isVisible, "and closes the window")

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotlate-scroll-keys-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let previous = Settings.shared.saveDirectory
        Settings.shared.saveDirectory = directory
        defer { Settings.shared.saveDirectory = previous; try? FileManager.default.removeItem(at: directory) }
        guard let w2 = open() else { return expect(false, "result window opens") }
        key(w2, "s", code: 1)
        let saved = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        expect(saved.count == 1 && !w2.isVisible, "S saves it to the save folder (\(saved))")

        let before = PinManager.shared.pins.count
        guard let w3 = open() else { return expect(false, "result window opens") }
        key(w3, "t", code: 17)
        expect(PinManager.shared.pins.count == before + 1 && !w3.isVisible, "T pins it")
        PinManager.shared.pins.last?.close()
    }

    @MainActor static func pinText() async {
        let h = CaptureHarness(lines: ["Settings", "Automatically check for updates", "直接在贴图上选择文字"])
        h.select(CGRect(x: 60, y: 60, width: 420, height: 110))
        guard let rep = h.export() else { return expect(false, "export") }
        let pin = PinManager.shared.pin(rep, frame: CGRect(origin: CGPoint(x: -4000, y: -4000), size: rep.size))
        let view = pin.testing_view
        for _ in 0..<300 where view.textLayout == nil { try? await Task.sleep(for: .milliseconds(100)) }
        guard let layout = view.textLayout else { return expect(false, "a new pin recognizes its text") }
        expect(layout.lines.count == 3, "three lines recognized (\(layout.lines.map(\.text)))")
        guard let auto = layout.lines.firstIndex(where: { $0.text.contains("check") }), auto + 1 < layout.lines.count else { return }
        let line = layout.lines[auto]
        let start = line.text.distance(from: line.text.startIndex, to: line.text.range(of: "check")!.lowerBound)
        // At 100% the view shows the image one to one.
        func point(_ l: Int, _ k: Int) -> CGPoint { CGPoint(x: layout.lines[l].boxes[k].minX + 0.5, y: layout.lines[l].rect.midY) }
        func mouse(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                               windowNumber: pin.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        let last = layout.lines[auto + 1]
        let end = CGPoint(x: last.rect.maxX + 30, y: last.rect.midY)
        view.mouseDown(with: mouse(.leftMouseDown, point(auto, start)))
        view.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: 200, y: 60)))
        view.mouseDragged(with: mouse(.leftMouseDragged, end))
        view.mouseUp(with: mouse(.leftMouseUp, end))
        let origin = pin.frame.origin
        expect(pin.frame.origin == origin && view.textSelection != nil, "dragging on text selects instead of moving the pin")
        NSPasteboard.general.clearContents()
        key(pin, "c", code: 8, flags: .command)
        let copied = NSPasteboard.general.string(forType: .string) ?? ""
        expect(copied == "check for updates\n" + last.text, "⌘C copies the selected text across lines (\(copied.debugDescription))")
        write(render(view) ?? rep, "pin-text-selection.png")

        view.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 400, y: 100)))
        view.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: 400, y: 100)))
        expect(view.textSelection == nil, "clicking off the text clears the selection")
        view.mouseDown(with: mouse(.leftMouseDown, CGPoint(x: 400, y: 100), clicks: 2))
        expect(pin.isVisible, "double-clicking a pin no longer closes it")
        let settings = layout.lines.firstIndex { $0.text == "Settings" } ?? 0
        view.mouseDown(with: mouse(.leftMouseDown, point(settings, 2), clicks: 2))
        expect(view.selectedText == layout.lines[settings].text, "double-click selects a word (\(view.selectedText ?? "nil"))")
        view.mouseDown(with: mouse(.leftMouseDown, point(auto, 2), clicks: 3))
        expect(view.selectedText == line.text, "triple-click selects the line")
        key(pin, "\u{1b}", code: 53)
        expect(view.textSelection == nil && pin.isVisible, "Esc first clears the selection")

        key(pin, "\u{1b}", code: 53)
        expect(!pin.isVisible, "Esc then closes the pin")
        PinManager.shared.closeAll()
    }

    /// Unbundled runs never start Sparkle; the settings switch still lands where Sparkle reads it.
    @MainActor static func updater() async {
        expect(!Updater.isAvailable, "an unbundled build does not start the updater")
        expect(Updater.versionString == "开发版", "an unbundled build calls itself 开发版 instead of a version")
        let model = SettingsModel(loadSecrets: false)
        expect(model.automaticallyChecksForUpdates, "automatic update checks are on by default")
        model.automaticallyChecksForUpdates = false
        expect(UserDefaults.standard.object(forKey: "SUEnableAutomaticChecks") as? Bool == false, "turning them off is saved at once, under Sparkle's key")
        model.automaticallyChecksForUpdates = true
        expect(Updater.shared.automaticallyChecks, "and turning them back on too")
    }
}

// MARK: - GIF recording

extension FeatureChecks {
    /// A 32BGRA frame of one color with a `mark`-colored square at `markAt`, like the stream delivers.
    @MainActor static func gifFrame(_ width: Int, _ height: Int, color: UInt32, mark: UInt32? = nil, markAt: CGPoint = .zero) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess, let buffer,
              CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess, let base = CVPixelBufferGetBaseAddress(buffer)
        else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let row = (base + y * rowBytes).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width {
                let inMark = mark != nil && x >= Int(markAt.x) && x < Int(markAt.x) + 10 && y >= Int(markAt.y) && y < Int(markAt.y) + 10
                row[x] = 0xFF00_0000 | (inMark ? mark! : color)
            }
        }
        return buffer
    }

    /// Colors (0xRRGGBB) of a pixel in every frame of a GIF file, as ImageIO composes them.
    @MainActor static func gifPixels(_ url: URL, x: Int, y: Int) -> (size: CGSize, colors: [UInt32])? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var size = CGSize.zero
        let colors = (0..<CGImageSourceGetCount(source)).compactMap { i -> UInt32? in
            guard let image = CGImageSourceCreateImageAtIndex(source, i, nil) else { return nil }
            size = CGSize(width: image.width, height: image.height)
            var px = [UInt8](repeating: 0, count: 4)
            guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return nil }
            // Draw so that pixel (x, y) from the top lands on the context's only pixel.
            ctx.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
            return UInt32(px[0]) << 16 | UInt32(px[1]) << 8 | UInt32(px[2])
        }
        return (size, colors)
    }

    /// Records synthetic frames through the real recorder (no screen stream) and checks the file and every way it ends.
    @MainActor static func gifRecording() async {
        expect(ToolbarAction.action(forKey: "g").map { if case .recordGIF = $0 { return true } else { return false } } == true,
               "G records a GIF")
        guard let screen = NSScreen.main else { return expect(false, "a screen") }
        let visible = screen.visibleFrame
        let rect = CGRect(x: visible.midX - 60, y: visible.midY - 40, width: 120, height: 80)

        func record(_ body: (GIFRecorder) async -> Void) async -> URL? {
            guard let recorder = GIFRecorder.start(rect: rect, screen: screen, capturesScreen: false) else { return nil }
            var result: URL?
            recorder.onFinished = { result = $0 }
            await body(recorder)
            for _ in 0..<100 where result == nil && GIFRecorder.current == nil { try? await Task.sleep(for: .milliseconds(20)) }
            return result
        }

        // Frames: gray; gray again (merged); gray with a red square; then one after stopping (dropped).
        var folder: URL?
        let url = await record { recorder in
            folder = recorder.fileURL.deletingLastPathComponent()
            expect(GIFRecorder.current === recorder, "the recorder is current while recording")
            expect(GIFRecorder.start(rect: rect, screen: screen, capturesScreen: false) == nil, "a second recording can't start meanwhile")
            expect(recorder.pixelWidth == 120 && recorder.pixelHeight == 80, "recorded at one pixel per point")
            let t = CACurrentMediaTime()
            recorder.ingest(gifFrame(120, 80, color: 0x808080)!, time: t)
            await recorder.testing_waitForEncoder()
            recorder.ingest(gifFrame(120, 80, color: 0x808080)!, time: t + 0.1)
            await recorder.testing_waitForEncoder()
            recorder.ingest(gifFrame(120, 80, color: 0x808080, mark: 0xFF0000, markAt: CGPoint(x: 50, y: 30))!, time: t + 0.2)
            await recorder.testing_waitForEncoder()
            recorder.testing_panel.setElapsed(73.4)
            expect(recorder.testing_panel.testing_time == "1:13", "the panel shows the elapsed time")
            if let view = recorder.testing_panel.contentView, let rep = render(view) { write(rep, "gif-panel.png") }
            recorder.stop(endTime: t + 0.7)
            recorder.ingest(gifFrame(120, 80, color: 0x0000FF)!, time: t + 0.8)
            expect(GIFRecorder.current == nil, "stopping ends the recording at once")
        }
        if let url, let read = gifPixels(url, x: 55, y: 35) {
            expect(read.size == CGSize(width: 120, height: 80), "the GIF is the region's size (\(read.size))")
            expect(read.colors == [0x808080, 0xFF0000], "identical frames merge and the late frame is dropped (\(read.colors.map { String($0, radix: 16) }))")
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)
            let delays = (0..<2).map { i -> Double in
                let props = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, i, nil) } as? [CFString: Any]
                let gif = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                return (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double) ?? -1
            }
            expect(abs(delays[0] - 0.2) < 0.001 && abs(delays[1] - 0.5) < 0.001, "delays follow the frames' times (\(delays))")
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        } else {
            expect(false, "stopping writes a readable GIF")
        }

        // Nothing recorded: no file is left behind.
        let empty = await record { recorder in
            folder = recorder.fileURL.deletingLastPathComponent()
            recorder.stop()
        }
        try? await Task.sleep(for: .milliseconds(100))
        expect(empty == nil && !FileManager.default.fileExists(atPath: folder!.path), "stopping before any frame keeps no file")

        // Cancel discards the file.
        let cancelled = await record { recorder in
            folder = recorder.fileURL.deletingLastPathComponent()
            recorder.ingest(gifFrame(120, 80, color: 0x00FF00)!, time: CACurrentMediaTime())
            await recorder.testing_waitForEncoder()
            recorder.cancel()
        }
        try? await Task.sleep(for: .milliseconds(100))
        expect(cancelled == nil && !FileManager.default.fileExists(atPath: folder!.path), "cancel discards the recording")

        // The time limit stops it by itself, keeping what was recorded.
        let limited = await record { recorder in
            recorder.maxDuration = 0.3
            recorder.ingest(gifFrame(120, 80, color: 0x00FF00)!, time: CACurrentMediaTime())
            try? await Task.sleep(for: .milliseconds(800))
            expect(GIFRecorder.current == nil, "the time limit ends the recording")
        }
        expect(limited.flatMap { gifPixels($0, x: 1, y: 1)?.colors } == [0x00FF00], "and keeps what was recorded")
        if let limited { try? FileManager.default.removeItem(at: limited.deletingLastPathComponent()) }
    }

    /// The result window copies the GIF as a file and as GIF data, saves it, and discards it on close.
    @MainActor static func gifResultKeys() async {
        guard let screen = NSScreen.main else { return expect(false, "a screen") }
        func makeGIF() -> GIFInfo? {
            let folder = GIFRecorder.temporaryFolder.appendingPathComponent(UUID().uuidString)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("Shotlate check.gif")
            var data = Data()
            guard let encoder = try? GIFEncoder(width: 200, height: 120, sink: { data.append($0) }) else { return nil }
            for i in 0..<10 {
                var pixels = [UInt32](repeating: 0xFFF0_F0F0, count: 200 * 120)
                for y in 40..<80 { for x in (i * 16)..<(i * 16 + 40) { pixels[y * 200 + x] = 0xFF29_94ED } }
                _ = try? encoder.add(pixels, time: Double(i) * 0.1)
            }
            try? encoder.finish(endTime: 1)
            guard (try? data.write(to: url)) != nil else { return nil }
            return GIFInfo(url: url, width: 200, height: 120, frames: 10, duration: 1, bytes: data.count)
        }
        func open() -> GIFResultWindow? {
            guard let info = makeGIF() else { return nil }
            GIFResultWindow.show(info, on: screen)
            return GIFResultWindow.testing_open.last
        }

        NSPasteboard.general.clearContents()
        guard let w1 = open() else { return expect(false, "result window opens") }
        if let view = w1.contentView, let rep = render(view) { write(rep, "gif-result.png") }
        key(w1, "c", code: 8)
        let gifType = NSPasteboard.PasteboardType(UTType.gif.identifier)
        let pasted = NSPasteboard.general.string(forType: .fileURL).flatMap(URL.init(string:))
        expect(NSPasteboard.general.data(forType: gifType).map { $0.starts(with: Array("GIF89a".utf8)) } == true, "C copies the GIF data")
        expect(pasted == w1.info.url && FileManager.default.fileExists(atPath: w1.info.url.path), "and the file, which stays for pasting")
        expect(!w1.isVisible, "and closes the window")
        try? FileManager.default.removeItem(at: w1.info.url.deletingLastPathComponent())

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("shotlate-gif-keys-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let previous = Settings.shared.saveDirectory
        Settings.shared.saveDirectory = directory
        defer { Settings.shared.saveDirectory = previous; try? FileManager.default.removeItem(at: directory) }
        guard let w2 = open() else { return expect(false, "result window opens") }
        key(w2, "s", code: 1)
        let saved = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        expect(saved == ["Shotlate check.gif"] && !w2.isVisible, "S saves it to the save folder (\(saved))")
        expect(!FileManager.default.fileExists(atPath: w2.info.url.path), "and the temporary file is removed")

        guard let w3 = open() else { return expect(false, "result window opens") }
        key(w3, "\u{1b}", code: 53)
        expect(!w3.isVisible && !FileManager.default.fileExists(atPath: w3.info.url.path), "Esc closes it and discards the file")
    }
}
