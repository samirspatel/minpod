import Foundation
import IOKit

/// Information about a click-wheel iPod currently visible on the USB bus
/// (even when Disk Mode / disk use is turned off and no volume is mounted).
public struct USBIPodInfo: Equatable, Sendable {
    public let productName: String
    public let serialGUID: String?
    public let productID: Int

    public init(productName: String, serialGUID: String?, productID: Int) {
        self.productName = productName
        self.serialGUID = serialGUID
        self.productID = productID
    }
}

/// Reads an iPod's FireWire GUID from the USB registry and detects iPods on
/// USB even before they mount in Disk Mode.
///
/// On modern iPods the on-disk SysInfo file is often empty, but the 64-bit
/// GUID is exposed as the device's USB serial number (e.g. "000A270013714700").
public enum FireWireGUID {
    /// Apple Inc. USB Vendor ID.
    private static let appleVendorID = 0x05AC
    /// USB Product ID range for click-wheel iPods (1G–5G, Mini, Photo, Video,
    /// Shuffle, Nano 1G–6G, Classic 6G/7G). iPhones/iPads/iPod Touch start at 0x1290.
    private static let clickWheelProductIDRange = 0x1201...0x1267

    /// Look up the FireWire GUID for the specific mounted iPod volume by walking
    /// its BSD disk up the IORegistry to its parent USB device, falling back to
    /// scanning connected USB iPods.
    public static func lookup(forMountPoint mountPoint: URL? = nil) -> String? {
        if let mountPoint, let exact = lookupViaMountPoint(mountPoint) {
            return exact
        }
        return connectedUSBIPods().compactMap(\.serialGUID).first
    }

    /// Return all click-wheel iPods currently connected over USB (whether or not
    /// Disk Mode is enabled).
    public static func connectedUSBIPods() -> [USBIPodInfo] {
        var found: [USBIPodInfo] = []
        var seen = Set<String>()
        for className in ["IOUSBHostDevice", "IOUSBDevice"] {
            for info in scan(serviceClass: className) {
                let key = "\(info.productID)-\(info.serialGUID ?? info.productName)"
                if seen.insert(key).inserted {
                    found.append(info)
                }
            }
            if !found.isEmpty { break }
        }
        return found
    }

    /// Resolve the exact USB device backing `mountPoint` via statfs -> BSD name
    /// -> IORegistry parent walk, so multiple plugged-in Apple devices never
    /// cross-pollinate GUIDs.
    private static func lookupViaMountPoint(_ mountPoint: URL) -> String? {
        var stats = statfs()
        guard statfs(mountPoint.path, &stats) == 0 else { return nil }
        let devPath = withUnsafePointer(to: stats.f_mntfromname) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(MNAMELEN)) {
                String(cString: $0)
            }
        }
        // e.g. "/dev/disk4s2" -> "disk4s2"
        let bsdName = devPath.hasPrefix("/dev/") ? String(devPath.dropFirst(5)) : devPath
        guard !bsdName.isEmpty,
              let matching = IOBSDNameMatching(kIOMainPortDefault, 0, bsdName) else {
            return nil
        }
        let media = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard media != 0 else { return nil }
        defer { IOObjectRelease(media) }

        var current: io_registry_entry_t = media
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }

        for _ in 0..<24 {
            if let serial = stringProperty(current, "USB Serial Number"), isGUID(serial) {
                return serial.uppercased()
            }
            var parent: io_registry_entry_t = 0
            let kr = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            if kr != KERN_SUCCESS || parent == 0 {
                current = 0
                break
            }
            current = parent
        }
        return nil
    }

    private static func scan(serviceClass: String) -> [USBIPodInfo] {
        guard let matching = IOServiceMatching(serviceClass) else { return [] }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var results: [USBIPodInfo] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            let vendorID = intProperty(service, "idVendor")
            let productID = intProperty(service, "idProduct")
            let product = stringProperty(service, "USB Product Name") ?? stringProperty(service, "kUSBProductString")
            let serial = stringProperty(service, "USB Serial Number") ?? stringProperty(service, "kUSBSerialNumberString")
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)

            guard vendorID == appleVendorID else { continue }
            let pid = productID ?? 0
            let nameLower = (product ?? "").lowercased()
            let isExcludedTouch = nameLower.contains("touch") || nameLower.contains("iphone") || nameLower.contains("ipad")
            let isIPodByPID = clickWheelProductIDRange.contains(pid)
            let isIPodByName = nameLower.contains("ipod") && !isExcludedTouch
            guard isIPodByPID || isIPodByName else { continue }

            let validGUID = serial.flatMap { isGUID($0) ? $0.uppercased() : nil }
            results.append(USBIPodInfo(
                productName: product ?? "iPod",
                serialGUID: validGUID,
                productID: pid
            ))
        }
        return results
    }

    private static func stringProperty(_ service: io_object_t, _ key: String) -> String? {
        guard let ref = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        return ref.takeRetainedValue() as? String
    }

    private static func intProperty(_ service: io_object_t, _ key: String) -> Int? {
        guard let ref = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0) else {
            return nil
        }
        return (ref.takeRetainedValue() as? NSNumber)?.intValue
    }

    /// 16 hexadecimal characters.
    private static func isGUID(_ s: String) -> Bool {
        s.count == 16 && s.allSatisfy { $0.isHexDigit }
    }
}
