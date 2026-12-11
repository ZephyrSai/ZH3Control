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

private final class MenubarPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

private final class MenubarHostingController: NSHostingController<PopoverRootView> {
    var onLayoutSizeChange: ((CGSize) -> Void)?

    override func viewDidLayout() {
        super.viewDidLayout()
        onLayoutSizeChange?(sizeThatFits(in: CGSize(width: 424, height: 2400)))
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panel: MenubarPanel!
    private var backdropView: NSVisualEffectView!
    private var hostingController: MenubarHostingController?
    private var controller: ZH3Controller!
    private var cancellables = Set<AnyCancellable>()
    private var globalMouseMonitor: Any?
    private var spaceObserver: Any?
    private var appSwitchObserver: Any?

    private var lastRenderedSymbol: String?
    private var lastRenderedTitle: String?
    private var pendingStatusItemUpdate: Bool = false

    // Fixed screen-coordinate anchor captured when opening from the status item
    private var anchorMidX: CGFloat = 0
    private var anchorTopY: CGFloat = 0
    private var activeScreenVisibleFrame: NSRect = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    private var pendingFrameUpdate: Bool = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = ZH3Controller()

        panel = MenubarPanel(
            contentRect: NSRect(x: 0, y: 0, width: 424, height: 620),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.onEscape = { [weak self] in
            self?.closePanel()
        }

        backdropView = NSVisualEffectView(frame: panel.contentRect(forFrameRect: panel.frame))
        backdropView.material = .popover
        backdropView.state = .active
        backdropView.blendingMode = .behindWindow
        backdropView.autoresizingMask = [.width, .height]
        backdropView.wantsLayer = true
        backdropView.layer?.cornerRadius = 12
        backdropView.layer?.masksToBounds = true
        backdropView.layer?.borderWidth = 0.75
        backdropView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        panel.contentView = backdropView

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

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.panel.isVisible else { return }
            self.closePanel()
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        spaceObserver = wsCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.closePanel()
            }
        }

        appSwitchObserver = wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            Task { @MainActor in
                self?.closePanel()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let globalMouseMonitor {
            NSEvent.removeMonitor(globalMouseMonitor)
        }
        let wsCenter = NSWorkspace.shared.notificationCenter
        if let spaceObserver { wsCenter.removeObserver(spaceObserver) }
        if let appSwitchObserver { wsCenter.removeObserver(appSwitchObserver) }
        controller.shutdown()
    }

    @objc private func handleStatusClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePanel(sender)
            return
        }
        if event.type == .rightMouseUp {
            closePanel()
            showQuickContextMenu()
        } else {
            togglePanel(sender)
        }
    }

    private func togglePanel(_ sender: NSStatusBarButton) {
        if panel.isVisible {
            closePanel()
        } else {
            openPanel(from: sender)
        }
    }

    private func openPanel(from sender: NSStatusBarButton) {
        let buttonScreenRect: NSRect
        if let btnWin = sender.window, btnWin.frame.width > 0 {
            let winRect = sender.convert(sender.bounds, to: nil)
            buttonScreenRect = btnWin.convertToScreen(winRect)
        } else {
            let mouse = NSEvent.mouseLocation
            buttonScreenRect = NSRect(x: mouse.x - 16, y: mouse.y - 24, width: 32, height: 24)
        }

        let screen = sender.window?.screen
            ?? NSScreen.screens.first(where: { $0.frame.contains(buttonScreenRect.origin) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let visibleFrame = screen?.visibleFrame ?? screenFrame
        activeScreenVisibleFrame = visibleFrame

        // Keep anchor pinned cleanly below the menubar in both normal and full-screen spaces
        let defaultMenuBarBottom = (visibleFrame.maxY < screenFrame.maxY - 2)
            ? visibleFrame.maxY
            : (screenFrame.maxY - 34)
        let rawTopY = (buttonScreenRect.minY > screenFrame.midY) ? (buttonScreenRect.minY - 6) : (defaultMenuBarBottom - 6)
        anchorTopY = min(screenFrame.maxY - 26, max(screenFrame.maxY - 64, rawTopY))
        anchorMidX = buttonScreenRect.midX

        let safeBottomY = visibleFrame.minY + 12
        let maxTotalHeight = max(460, anchorTopY - safeBottomY)
        let maxBodyHeight = max(340, maxTotalHeight - 140)

        let rootView = PopoverRootView(controller: controller, maxBodyHeight: maxBodyHeight)
        let hosting = MenubarHostingController(rootView: rootView)
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.onLayoutSizeChange = { [weak self] size in
            self?.schedulePanelResize(to: size)
        }

        hosting.view.frame = backdropView.bounds
        hosting.view.autoresizingMask = [.width, .height]
        backdropView.subviews.forEach { $0.removeFromSuperview() }
        backdropView.addSubview(hosting.view)
        self.hostingController = hosting

        hosting.view.layoutSubtreeIfNeeded()
        let initialSize = hosting.sizeThatFits(in: CGSize(width: 424, height: 2400))
        applyPanelFrame(for: initialSize)

        panel.makeKeyAndOrderFront(nil)
    }

    private func closePanel() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        backdropView.subviews.forEach { $0.removeFromSuperview() }
        hostingController = nil
        controller.trimIdleMemory()

        if pendingStatusItemUpdate {
            pendingStatusItemUpdate = false
            updateStatusItem()
        }
    }

    private func schedulePanelResize(to size: CGSize) {
        guard panel.isVisible, !pendingFrameUpdate else { return }
        pendingFrameUpdate = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingFrameUpdate = false
            guard self.panel.isVisible, let hosting = self.hostingController else { return }
            self.applyPanelFrame(for: hosting.sizeThatFits(in: CGSize(width: 424, height: 2400)))
        }
    }

    private func applyPanelFrame(for fittingSize: CGSize) {
        let width = max(424, fittingSize.width)
        let safeBottomY = activeScreenVisibleFrame.minY + 12
        let maxHeight = max(460, anchorTopY - safeBottomY)
        let height = min(max(360, fittingSize.height), maxHeight)

        let minX = activeScreenVisibleFrame.minX + 8
        let maxX = max(minX, activeScreenVisibleFrame.maxX - width - 8)
        let originX = min(maxX, max(minX, (anchorMidX - width * 0.5).rounded()))
        let originY = max(safeBottomY, (anchorTopY - height).rounded())

        let target = NSRect(x: originX, y: originY, width: width.rounded(), height: height.rounded())
        let cur = panel.frame
        if abs(cur.origin.x - target.origin.x) > 0.5 ||
           abs(cur.origin.y - target.origin.y) > 0.5 ||
           abs(cur.size.width - target.size.width) > 0.5 ||
           abs(cur.size.height - target.size.height) > 0.5 {
            panel.setFrame(target, display: true, animate: false)
        }
    }

    private func scheduleStatusItemUpdate() {
        if panel.isVisible {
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
