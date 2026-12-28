import AppKit
import Carbon
import Foundation
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let server = ServerProcess()
    private var stopping = false
    private var openingLogs = false
    private var loginItem: NSMenuItem!
    private var logsURL: URL { Self.applicationSupportURL.appendingPathComponent("logs/ktvibes.log") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Self.makeStatusImage()
        statusItem.button?.toolTip = "KTVibes"

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "Open Player", action: #selector(openPlayer), keyEquivalent: "")
        menu.addItem(withTitle: "Show Logs", action: #selector(showLogs), keyEquivalent: "")
        menu.addItem(.separator())
        loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        menu.addItem(loginItem)
        refreshLoginItemState()
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        statusItem.menu = menu

        let backgroundLaunch = CommandLine.arguments.contains("--background") || Self.launchedAsLoginItem
        startKTVibes(openBrowser: !backgroundLaunch)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !stopping else { return .terminateCancel }
        setStopping(true)
        server.stop { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshLoginItemState()
    }

    private func startKTVibes(openBrowser: Bool) {
        guard let resources = Bundle.main.resourceURL, let executable = Bundle.main.executableURL else { return }
        let script = resources.appendingPathComponent("setup-and-run.sh")
        let environment = ProcessInfo.processInfo.environment.merging([
            "KTVIBES_APP_SUPPORT": Self.applicationSupportURL.path,
            "KTVIBES_APP_RESOURCES": resources.path,
            "KTVIBES_OPEN_BROWSER": openBrowser ? "1" : "0"
        ]) { _, new in new }
        server.onExit = { [weak self] in
            self?.statusItem.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "KTVibes stopped")
            self?.statusItem.button?.toolTip = "KTVibes (stopped)"
        }
        do {
            try server.start(executable: executable, script: script, environment: environment, logURL: logsURL)
        } catch {
            NSLog("Could not start KTVibes: %@", error.localizedDescription)
            showAlert(title: "Could not start KTVibes", message: error.localizedDescription)
        }
    }

    @objc private func openPlayer() {
        let port = Self.readServerPort()
        NSWorkspace.shared.open(URL(string: "http://127.0.0.1:\(port)")!)
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            SMAppService.openSystemSettingsLoginItems()
        }
        refreshLoginItemState()
    }

    private func refreshLoginItemState() {
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func showLogs() {
        guard !openingLogs else { return }
        openingLogs = true
        let shellCommand = "tail -n 200 -F '\(logsURL.path.replacingOccurrences(of: "'", with: "'\\''"))'"
        let escaped = shellCommand.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = """
        tell application "Terminal"
            activate
            set targetTab to missing value
            repeat with candidateWindow in windows
                repeat with candidateTab in tabs of candidateWindow
                    if custom title of candidateTab is "KTVibes Logs" then set targetTab to candidateTab
                end repeat
            end repeat
            if targetTab is missing value then
                set targetTab to do script "\(escaped)"
                set custom title of targetTab to "KTVibes Logs"
            else
                set index of (window of targetTab) to 1
            end if
        end tell
        """
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", appleScript]
        let errorPipe = Pipe()
        task.standardError = errorPipe
        task.terminationHandler = { [weak self] finished in
            let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
            DispatchQueue.main.async {
                self?.openingLogs = false
                if finished.terminationStatus != 0 {
                    self?.showAlert(
                        title: "Could not show KTVibes logs",
                        message: "Check that Terminal is available, then try again.\n\(String(decoding: data, as: UTF8.self))"
                    )
                }
            }
        }
        do { try task.run() }
        catch {
            openingLogs = false
            showAlert(
                title: "Could not show KTVibes logs",
                message: "Check that Terminal is available, then try again.\n\(error.localizedDescription)"
            )
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    private func setStopping(_ value: Bool) {
        stopping = value
        statusItem.menu?.autoenablesItems = false
        statusItem.menu?.items.forEach { $0.isEnabled = !value }
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private static var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication else { return false }
        let reason = event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        return reason == keyAELaunchedAsLogInItem || reason == keyAELaunchedAsServiceItem
    }

    private static func readServerPort(supportURL: URL = applicationSupportURL) -> Int {
        let portURL = supportURL.appendingPathComponent("data/cache/server-port")
        guard let raw = try? String(contentsOf: portURL, encoding: .utf8) else { return 8765 }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = Int(trimmed), (1...65535).contains(port) else { return 8765 }
        return port
    }

    private static var applicationSupportURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KTVibes", isDirectory: true)
    }

    private static func makeStatusImage() -> NSImage {
        let size = NSSize(width: 21, height: 20)
        let image = NSImage(size: size)
        image.lockFocus()
        let font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let text = NSAttributedString(string: "KT", attributes: [
            .font: font,
            .kern: -0.7,
            .foregroundColor: NSColor.black
        ])
        let bounds = text.boundingRect(
            with: NSSize(width: size.width, height: size.height),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let origin = NSPoint(
            x: (size.width - bounds.width) / 2 - bounds.minX,
            y: (size.height - bounds.height) / 2 - bounds.minY
        )
        text.draw(at: origin)
        image.unlockFocus()
        image.isTemplate = true
        return image
    }
}

@main
enum KTVibesLauncher {
    static func main() {
        runServerHelperIfRequested()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
