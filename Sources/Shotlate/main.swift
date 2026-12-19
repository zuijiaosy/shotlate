import AppKit

/// Keep the file open for the life of the menu app. The kernel releases the lock even after a crash.
func lockMenuBarInstance(at url: URL) throws -> FileHandle? {
    let flags = O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW
    let fd = open(url.path, flags, 0o600)
    if fd >= 0 { return FileHandle(fileDescriptor: fd, closeOnDealloc: true) }
    if errno == EWOULDBLOCK { return nil }
    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
}

DevTools.runIfRequested()

// Carbon delivers one shortcut to every registered copy, including a local build.
let identifier = Bundle.main.bundleIdentifier ?? "app.shotlate.Shotlate"
let lockURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(identifier).lock")
let instanceLock: FileHandle?
do {
    guard let lock = try lockMenuBarInstance(at: lockURL) else { exit(EXIT_SUCCESS) }
    instanceLock = lock
} catch {
    NSLog("无法锁定 Shotlate 实例，改用运行中的应用列表检查：%@", error.localizedDescription)
    instanceLock = nil
}

let app = NSApplication.shared
// Older releases don't acquire the lock.
if NSRunningApplication.runningApplications(withBundleIdentifier: identifier).contains(where: {
    $0 != .current && $0.isFinishedLaunching && !$0.isTerminated
}) {
    exit(EXIT_SUCCESS)
}

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
withExtendedLifetime(instanceLock) { app.run() }
