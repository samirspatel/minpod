import Foundation
import IOKit
#if canImport(AppKit)
import AppKit
#endif

/// Watches for mounted iPod volumes AND raw USB iPod connections (so Minpod can
/// guide the user to enable Disk Mode if an iPod is plugged in without it).
public final class IPodDetector {
    public var onChange: (([IPodDevice]) -> Void)?
    public var onUSBChange: (([USBIPodInfo]) -> Void)?

    private var notifyPort: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    private var started = false

    public init() {}

    deinit {
        stop()
    }

    public func start() {
        guard !started else { return }
        started = true
        #if canImport(AppKit)
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(self, selector: #selector(volumesChanged),
                       name: NSWorkspace.didMountNotification, object: nil)
        nc.addObserver(self, selector: #selector(volumesChanged),
                       name: NSWorkspace.didUnmountNotification, object: nil)
        nc.addObserver(self, selector: #selector(volumesChanged),
                       name: NSWorkspace.didRenameVolumeNotification, object: nil)
        #endif
        startUSBNotifications()
    }

    public func stop() {
        guard started else { return }
        started = false
        #if canImport(AppKit)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        #endif
        if addedIterator != 0 {
            IOObjectRelease(addedIterator)
            addedIterator = 0
        }
        if removedIterator != 0 {
            IOObjectRelease(removedIterator)
            removedIterator = 0
        }
        if let port = notifyPort {
            IONotificationPortDestroy(port)
            notifyPort = nil
        }
    }

    private func startUSBNotifications() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        notifyPort = port
        let runLoopSource = IONotificationPortGetRunLoopSource(port).takeUnretainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { refcon, iterator in
            // Must drain the iterator so IOKit continues arming future notifications.
            var svc = IOIteratorNext(iterator)
            while svc != 0 {
                IOObjectRelease(svc)
                svc = IOIteratorNext(iterator)
            }
            guard let refcon else { return }
            let detector = Unmanaged<IPodDetector>.fromOpaque(refcon).takeUnretainedValue()
            detector.usbDevicesChanged()
        }

        if let matchAdd = IOServiceMatching("IOUSBHostDevice") {
            let kr = IOServiceAddMatchingNotification(port, kIOMatchedNotification, matchAdd, callback, selfPtr, &addedIterator)
            if kr == KERN_SUCCESS {
                var svc = IOIteratorNext(addedIterator)
                while svc != 0 { IOObjectRelease(svc); svc = IOIteratorNext(addedIterator) }
            }
        }
        if let matchRemove = IOServiceMatching("IOUSBHostDevice") {
            let kr = IOServiceAddMatchingNotification(port, kIOTerminatedNotification, matchRemove, callback, selfPtr, &removedIterator)
            if kr == KERN_SUCCESS {
                var svc = IOIteratorNext(removedIterator)
                while svc != 0 { IOObjectRelease(svc); svc = IOIteratorNext(removedIterator) }
            }
        }
    }

    @objc private func volumesChanged() {
        onChange?(currentDevices())
        onUSBChange?(connectedUSBIPods())
    }

    private func usbDevicesChanged() {
        onUSBChange?(connectedUSBIPods())
        onChange?(currentDevices())
    }

    public func connectedUSBIPods() -> [USBIPodInfo] {
        FireWireGUID.connectedUSBIPods()
    }

    public func currentDevices() -> [IPodDevice] {
        let fm = FileManager.default
        let urls = fm.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey],
                                        options: [.skipHiddenVolumes]) ?? []
        var devices: [IPodDevice] = []
        for url in urls {
            let control = url.appendingPathComponent("iPod_Control")
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: control.path, isDirectory: &isDir), isDir.boolValue else { continue }
            devices.append(makeDevice(at: url))
        }
        return devices
    }

    private func makeDevice(at url: URL) -> IPodDevice {
        let resolvedName = (try? url.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? nil
        let name = resolvedName ?? url.lastPathComponent
        let deviceDir = url.appendingPathComponent("iPod_Control/Device")
        let info = DeviceInfo.read(deviceDir: deviceDir)
        // SysInfo is frequently empty on modern iPods; resolve the exact USB GUID
        // for this mounted volume.
        let guid = info.firewireGUID ?? FireWireGUID.lookup(forMountPoint: url)
        return IPodDevice(
            mountPoint: url,
            volumeName: name,
            firewireGUID: guid,
            modelNumber: info.modelNumber,
            serialNumber: info.serialNumber,
            family: IPodModelTable.family(modelNumber: info.modelNumber, hasSysInfoExtended: info.hasSysInfoExtended)
        )
    }
}

/// Reads FirewireGUID / model / serial from SysInfo (text) and SysInfoExtended (plist).
struct DeviceInfo {
    var firewireGUID: String?
    var modelNumber: String?
    var serialNumber: String?
    var hasSysInfoExtended: Bool

    static func read(deviceDir: URL) -> DeviceInfo {
        var out = DeviceInfo(firewireGUID: nil, modelNumber: nil, serialNumber: nil, hasSysInfoExtended: false)

        // Plain-text SysInfo: "FirewireGuid: 0x000A2700..." etc.
        if let text = try? String(contentsOf: deviceDir.appendingPathComponent("SysInfo"), encoding: .utf8) {
            for line in text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }) {
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2 else { continue }
                let key = parts[0].lowercased()
                let value = parts[1]
                switch key {
                case "firewireguid": out.firewireGUID = normalizeGUID(value)
                case "modelnumstr": out.modelNumber = normalizeModel(value)
                case "pszserialnumber", "serialnumber": out.serialNumber = value
                default: break
                }
            }
        }

        // XML plist SysInfoExtended overrides/fills gaps.
        let extURL = deviceDir.appendingPathComponent("SysInfoExtended")
        if let data = try? Data(contentsOf: extURL),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            out.hasSysInfoExtended = true
            if let g = plist["FireWireGUID"] as? String { out.firewireGUID = normalizeGUID(g) }
            if let m = plist["ModelNumber"] as? String { out.modelNumber = normalizeModel(m) }
            if let s = plist["SerialNumber"] as? String { out.serialNumber = s }
        }
        return out
    }

    private static func normalizeGUID(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces).uppercased()
        if s.hasPrefix("0X") { s.removeFirst(2) }
        return s
    }

    private static func normalizeModel(_ raw: String) -> String {
        // SysInfo often stores model as "xMA002xx"; strip leading 'x' padding.
        var s = raw.trimmingCharacters(in: .whitespaces)
        while s.hasPrefix("x") || s.hasPrefix("X") { s.removeFirst() }
        return s
    }
}
