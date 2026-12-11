import Foundation
import IOKit
import IOKit.usb

public struct ZH3USBInfo: Sendable, Equatable {
    public let isConnected: Bool
    public let vendorID: Int
    public let productID: Int
    public let firmwareVersion: String
    public let linkSpeedMbps: Int?
    public let locationID: UInt32?

    public static let disconnected = ZH3USBInfo(
        isConnected: false,
        vendorID: 0x152A,
        productID: 0x889B,
        firmwareVersion: "—",
        linkSpeedMbps: nil,
        locationID: nil
    )
}

@MainActor
public final class ZH3USBMonitor {
    public static let vendorID: Int = 0x152A
    public static let productID: Int = 0x889B

    private var notifyPort: IONotificationPortRef?
    private var matchedIter: io_iterator_t = 0
    private var terminatedIter: io_iterator_t = 0
    private var onChange: ((ZH3USBInfo) -> Void)?

    public init() {}

    public func start(onChange: @escaping (ZH3USBInfo) -> Void) {
        self.onChange = onChange
        stop()

        let port = IONotificationPortCreate(kIOMainPortDefault)
        self.notifyPort = port
        guard let port else { return }

        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)

        let matchedDict = Self.matchingDictionary()
        let terminatedDict = Self.matchingDictionary()

        let context = Unmanaged.passUnretained(self).toOpaque()

        IOServiceAddMatchingNotification(
            port,
            kIOMatchedNotification,
            matchedDict,
            { ctx, iter in
                guard let ctx else { return }
                let monitor = Unmanaged<ZH3USBMonitor>.fromOpaque(ctx).takeUnretainedValue()
                ZH3USBMonitor.drainIterator(iter)
                Task { @MainActor in
                    monitor.refresh()
                }
            },
            context,
            &matchedIter
        )
        Self.drainIterator(matchedIter)

        IOServiceAddMatchingNotification(
            port,
            kIOTerminatedNotification,
            terminatedDict,
            { ctx, iter in
                guard let ctx else { return }
                let monitor = Unmanaged<ZH3USBMonitor>.fromOpaque(ctx).takeUnretainedValue()
                ZH3USBMonitor.drainIterator(iter)
                Task { @MainActor in
                    monitor.refresh()
                }
            },
            context,
            &terminatedIter
        )
        Self.drainIterator(terminatedIter)

        refresh()
    }

    public func stop() {
        if matchedIter != 0 {
            IOObjectRelease(matchedIter)
            matchedIter = 0
        }
        if terminatedIter != 0 {
            IOObjectRelease(terminatedIter)
            terminatedIter = 0
        }
        if let port = notifyPort {
            IONotificationPortDestroy(port)
            notifyPort = nil
        }
    }

    public func refresh() {
        onChange?(Self.queryCurrentUSBInfo())
    }

    public static func queryCurrentUSBInfo() -> ZH3USBInfo {
        let dict = matchingDictionary()
        let service = IOServiceGetMatchingService(kIOMainPortDefault, dict)
        guard service != 0 else {
            return .disconnected
        }
        defer { IOObjectRelease(service) }

        let bcdDevice = intProperty(service, key: "bcdDevice") ?? 0
        let major = (bcdDevice >> 8) & 0xFF
        let minor = bcdDevice & 0xFF
        let fw = bcdDevice > 0 ? String(format: "v%d.%02x", major, minor) : "Unknown"

        let speedBps = intProperty(service, key: "UsbLinkSpeed")
        let speedMbps = speedBps.map { $0 / 1_000_000 }
        let locationID = intProperty(service, key: "locationID").map { UInt32($0) }

        return ZH3USBInfo(
            isConnected: true,
            vendorID: vendorID,
            productID: productID,
            firmwareVersion: fw,
            linkSpeedMbps: speedMbps,
            locationID: locationID
        )
    }

    private static func matchingDictionary() -> CFMutableDictionary {
        let dict = IOServiceMatching("IOUSBHostDevice") as NSMutableDictionary
        dict["idVendor"] = vendorID
        dict["idProduct"] = productID
        return dict
    }

    private static func drainIterator(_ iter: io_iterator_t) {
        while case let obj = IOIteratorNext(iter), obj != 0 {
            IOObjectRelease(obj)
        }
    }

    private static func intProperty(_ service: io_service_t, key: String) -> Int? {
        guard let cf = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        return (cf as? NSNumber)?.intValue
    }
}
