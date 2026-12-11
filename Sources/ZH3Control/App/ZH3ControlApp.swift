import AppKit
import SwiftUI
import Combine

@main
struct ZH3ControlAppEntry {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var controller: ZH3Controller!
    private var cancellables = Set<AnyCancellable>()
    private var eventMonitor: Any?

    private var lastRenderedSymbol: String?
    private var lastRenderedTitle: String?
    private var pendingStatusItemUpdate: Bool = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = ZH3Controller()

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        Publishers.CombineLatest4(
            controller.$usbInfo,
            controller.$currentSampleRate,
            controller.$menuBarStyle,
            controller.$zh3Device
        )
        .combineLatest(
            controller.$defaultOutputDeviceID,
            controller.$xbassEnabled,
            controller.$autoEqEnabled
        )
        .combineLatest(controller.$spatialParameters)
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.scheduleStatusItemUpdate()
        }
        .store(in: &cancellables)

        updateStatusItem()

        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.popover.isShown else { return }
            self.popover.performClose(nil)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
        }
        controller.shutdown()
    }

    func popoverDidClose(_ notification: Notification) {
        // Release SwiftUI hosting view hierarchy & transient catalog search list while idle in menubar
        popover.contentViewController = nil
        controller.trimIdleMemory()

        if pendingStatusItemUpdate {
            pendingStatusItemUpdate = false
            updateStatusItem()
        }
    }

    @objc private func handleStatusClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }
        if event.type == .rightMouseUp {
            showQuickContextMenu()
        } else {
            togglePopover(sender)
        }
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            if popover.contentViewController == nil {
                let hosting = NSHostingController(rootView: PopoverRootView(controller: controller))
                hosting.sizingOptions = [.preferredContentSize]
                popover.contentViewController = hosting
            }
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func scheduleStatusItemUpdate() {
        if popover.isShown {
            pendingStatusItemUpdate = true
            return
        }
        updateStatusItem()
    }

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        let symbolName = controller.isZH3Connected ? "hifispeaker.fill" : "hifispeaker"
        let nextTitle = controller.menuBarTitle.map { " \($0)" } ?? ""

        if symbolName == lastRenderedSymbol && nextTitle == lastRenderedTitle {
            return
        }

        if symbolName != lastRenderedSymbol {
            let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Fosi Audio ZH3")
            image?.isTemplate = true
            button.image = image
            lastRenderedSymbol = symbolName
        }

        if nextTitle != lastRenderedTitle {
            button.imagePosition = nextTitle.isEmpty ? .imageOnly : .imageLeading
            button.title = nextTitle
            if !nextTitle.isEmpty {
                button.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            }
            lastRenderedTitle = nextTitle
        }
    }

    private func showQuickContextMenu() {
        let menu = NSMenu()

        let titleItem = NSMenuItem(
            title: controller.isZH3Connected ? "Fosi Audio ZH3 (\(controller.usbInfo.firmwareVersion))" : "ZH3 Disconnected",
            action: nil,
            keyEquivalent: ""
        )
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        if controller.isZH3Connected {
            let routeItem = NSMenuItem(title: "Route Output to Fosi Audio ZH3", action: #selector(routeToZH3), keyEquivalent: "")
            routeItem.target = self
            routeItem.state = controller.isZH3RoutedAsOutput ? .on : .off
            menu.addItem(routeItem)

            let xbassTitle = controller.isHALDriverInstalled ? "XBass+ Analog Sub-Bass Lift" : "XBass+ (Install Driver in App)"
            let xbassItem = NSMenuItem(title: xbassTitle, action: #selector(toggleXBass), keyEquivalent: "")
            xbassItem.target = self
            xbassItem.isEnabled = controller.isHALDriverInstalled
            xbassItem.state = controller.isXBassBridgeActive ? .on : .off
            menu.addItem(xbassItem)

            if !controller.availableSampleRates.isEmpty {
                let ratesMenu = NSMenu()
                for rate in controller.availableSampleRates {
                    let item = NSMenuItem(
                        title: CoreAudioHelper.formatSampleRateLabel(rate),
                        action: #selector(selectSampleRate(_:)),
                        keyEquivalent: ""
                    )
                    item.target = self
                    item.representedObject = rate
                    item.state = abs(controller.currentSampleRate - rate) < 1.0 ? .on : .off
                    ratesMenu.addItem(item)
                }
                let ratesParent = NSMenuItem(title: "Sample Rate", action: nil, keyEquivalent: "")
                ratesParent.submenu = ratesMenu
                menu.addItem(ratesParent)
            }

            if !controller.availableBitDepths.isEmpty {
                let bitsMenu = NSMenu()
                for bits in controller.availableBitDepths {
                    let item = NSMenuItem(
                        title: "\(bits)-bit PCM",
                        action: #selector(selectBitDepth(_:)),
                        keyEquivalent: ""
                    )
                    item.target = self
                    item.representedObject = bits
                    item.state = controller.currentBitDepth == bits ? .on : .off
                    bitsMenu.addItem(item)
                }
                let bitsParent = NSMenuItem(title: "Bit Depth", action: nil, keyEquivalent: "")
                bitsParent.submenu = bitsMenu
                menu.addItem(bitsParent)
            }

            menu.addItem(.separator())
        }

        let quitItem = NSMenuItem(title: "Quit ZH3 Control", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func routeToZH3() {
        controller.routeDirectToZH3()
    }

    @objc private func toggleXBass() {
        controller.setXBassEnabled(!controller.xbassEnabled)
    }

    @objc private func selectSampleRate(_ sender: NSMenuItem) {
        if let rate = sender.representedObject as? Double {
            controller.setSampleRate(rate)
        }
    }

    @objc private func selectBitDepth(_ sender: NSMenuItem) {
        if let bits = sender.representedObject as? UInt32 {
            controller.setBitDepth(bits)
        }
    }

    @objc private func quitApp() {
        controller.shutdown()
        NSApp.terminate(nil)
    }
}
