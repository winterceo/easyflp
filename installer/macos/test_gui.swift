import AppKit
import CoreGraphics

struct TestError: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

func pump(_ seconds: TimeInterval) {
    let end = Date(timeIntervalSinceNow: seconds)
    repeat {
        if let event = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.02),
                                       inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
    } while Date() < end
}

func waitFor<T>(_ message: String, _ read: () -> T?) throws -> T {
    let end = Date(timeIntervalSinceNow: 12)
    repeat {
        if let value = read() { return value }
        pump(0.1)
    } while Date() < end
    throw TestError(message)
}

func windowBounds(_ pid: pid_t) -> CGRect? {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                             kCGNullWindowID) as? [[String: Any]] ?? []
    for window in windows where window[kCGWindowOwnerPID as String] as? Int32 == pid {
        guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
              rect.width >= 700, rect.height >= 450 else { continue }
        return rect
    }
    return nil
}

func mouse(_ type: CGEventType, _ point: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point,
            mouseButton: .left)?.post(tap: .cghidEventTap)
}

func click(_ point: CGPoint) {
    mouse(.mouseMoved, point)
    pump(0.2)
    mouse(.leftMouseDown, point)
    pump(0.1)
    mouse(.leftMouseUp, point)
    pump(0.3)
}

func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        pump(0.1)
    }
}

func typeText(_ text: String) {
    let units = Array(text.utf16)
    for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
        event?.flags = []
        units.withUnsafeBufferPointer {
            event?.keyboardSetUnicodeString(stringLength: $0.count, unicodeString: $0.baseAddress!)
        }
        event?.post(tap: .cghidEventTap)
        pump(0.2)
    }
}

func screenshot(_ path: URL) {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID)
    let text = "\(String(describing: windows))\nFront app: \(String(describing: NSWorkspace.shared.frontmostApplication))"
    try? text.write(to: path.appendingPathExtension("txt"), atomically: true, encoding: .utf8)
    guard CGPreflightScreenCaptureAccess() else { return }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    task.arguments = ["-x", path.path]
    try? task.run()
    let end = Date(timeIntervalSinceNow: 3)
    while task.isRunning && Date() < end { pump(0.1) }
    if task.isRunning { task.terminate() }
}

final class FileSource: NSView, NSDraggingSource {
    let file: URL
    init(_ file: URL) {
        self.file = file
        super.init(frame: NSRect(x: 0, y: 0, width: 70, height: 70))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(bounds, contents: NSWorkspace.shared.icon(forFile: file.path))
        beginDraggingSession(with: [item], event: event, source: self)
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation { .copy }
}

func drop(_ file: URL, onto window: CGRect) {
    let from = CGPoint(x: window.minX + 55, y: window.midY)
    let to = CGPoint(x: window.midX, y: window.midY)
    let frame = NSRect(x: from.x - 35, y: CGDisplayBounds(CGMainDisplayID()).height - from.y - 35,
                       width: 70, height: 70)
    let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    panel.contentView = FileSource(file)
    panel.level = .floating
    panel.orderFrontRegardless()
    pump(0.3)
    DispatchQueue.global().async {
        mouse(.mouseMoved, from)
        mouse(.leftMouseDown, from)
        Thread.sleep(forTimeInterval: 0.2)
        for i in 1...40 {
            mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * CGFloat(i) / 40, y: to.y))
            Thread.sleep(forTimeInterval: 0.025)
        }
        mouse(.leftMouseUp, to)
    }
    pump(2)
    panel.orderOut(nil)
}

func test(_ method: String, _ bundle: URL, _ fixtures: URL) throws {
    let file = fixtures.appendingPathComponent("\(method).flp")
    let suffix = method == "picker" ? "_easy" : "_easy2083"
    let output = fixtures.appendingPathComponent("\(method)\(suffix).flp")
    let expected = try Data(contentsOf: fixtures.appendingPathComponent("project\(suffix).flp"))
    guard !FileManager.default.fileExists(atPath: output.path) else {
        throw TestError("Output already exists: \(output.path)")
    }
    let open = try Process.run(URL(fileURLWithPath: "/usr/bin/open"), arguments: ["-n", bundle.path])
    open.waitUntilExit()
    guard open.terminationStatus == 0 else { throw TestError("Launch Services failed") }
    let app = try waitFor("easyFLP did not launch") {
        NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.mjkzy.easyflp")
            .first { $0.bundleURL?.resolvingSymlinksInPath().path == bundle.resolvingSymlinksInPath().path && !$0.isTerminated }
    }
    defer { app.terminate() }
    app.activate(options: [.activateIgnoringOtherApps])
    let rect = try waitFor("easyFLP did not display its main window") { windowBounds(app.processIdentifier) }
    pump(0.8)
    screenshot(fixtures.appendingPathComponent("\(method)-launched.png"))
    if method == "picker" {
        click(CGPoint(x: rect.midX, y: rect.midY))
        _ = try waitFor("The file picker did not open") {
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
            return windows.contains { $0[kCGWindowName as String] as? String == "Open" } ? true : nil
        }
        screenshot(fixtures.appendingPathComponent("picker-dialog.png"))
        key(5, [.maskCommand, .maskShift])  // Go to Folder
        pump(3.0)
        typeText(file.path)
        pump(1.0)
        key(36)
        pump(0.7)
        screenshot(fixtures.appendingPathComponent("picker-selected.png"))
        pump(0.7)
        key(36)
    } else {
        drop(file, onto: rect)
    }
    pump(0.8)
    app.activate(options: [.activateIgnoringOtherApps])
    screenshot(fixtures.appendingPathComponent("\(method)-loaded.png"))
    let buttonX: CGFloat = method == "picker" ? 150 : 254
    click(CGPoint(x: rect.minX + buttonX, y: rect.minY + 22))
    pump(0.5)
    screenshot(fixtures.appendingPathComponent("\(method)-converted.png"))
    _ = try waitFor("\(method): the GUI did not write the expected \(suffix) project") {
        (try? Data(contentsOf: output)) == expected ? true : nil
    }
    print("\(method): GUI output matches the CLI conversion")
    app.terminate()
    _ = try waitFor("easyFLP did not quit") { app.isTerminated ? true : nil }
}

do {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    NSApp.finishLaunching()
    guard CGPreflightPostEventAccess() else {
        throw TestError("This runner cannot send desktop input. GUI checks did not run.")
    }
    let bundle = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    let fixtures = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
    for method in ["picker", "drop"] { try test(method, bundle, fixtures) }
} catch {
    FileHandle.standardError.write(Data("\(error)\n".utf8))
    exit(1)
}
