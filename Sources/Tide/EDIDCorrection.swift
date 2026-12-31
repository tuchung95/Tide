import Foundation
import IOKit

/// Tells macOS the truth about a monitor that describes itself wrongly.
///
/// A monitor's EDID can name the right preferred resolution and still flag
/// 1920×1080 as its native one, often along with a 16:9 picture size. macOS
/// goes by the flag: whatever the monitor mirrors from a virtual display is
/// then sent to it as 1080p at 60 Hz, even if the panel is a 2520×1680 one
/// at 90. Given the same EDID without those mistakes, it uses the panel.
///
/// Only macOS's copy changes, nothing is written to the monitor. The
/// correction goes away with this object, and at the latest on a restart.
/// Applying or undoing it makes the picture go away for a moment.
///
/// Apple Silicon only, through a private IOKit call, like DDCService.
final class EDIDCorrection {

    private let service: CFTypeRef
    private let setVirtualEDID: SetVirtualEDID

    /// Nil when there's nothing to correct, or no way to tell which port
    /// the monitor is on. macOS takes a second or two to act on it.
    init?(for display: DisplayInfo, panel: DisplaySize) {
        guard let symbols = Self.symbols else { return nil }
        let candidates = Self.externalServices(symbols).filter { $0.edid.map { Self.isEDID($0, of: display) } ?? false }
        // Two identical monitors without serial numbers: can't tell them apart.
        guard candidates.count == 1, let edid = candidates[0].edid,
              let corrected = Self.corrected(edid, panel: panel)
        else { return nil }

        service = candidates[0].service
        setVirtualEDID = symbols.setVirtualEDID
        let status = setVirtualEDID(service, 1, Data(corrected) as CFData)
        guard status == kIOReturnSuccess else {
            NSLog("Tide: EDID correction rejected (\(String(UInt32(bitPattern: status), radix: 16)))")
            return nil
        }
    }

    deinit {
        _ = setVirtualEDID(service, 0, nil)
    }

    // MARK: - EDID

    /// The same EDID with the panel's resolution as the only native one and
    /// a picture size of the same shape. Nil if it's fine already, or not
    /// what this code understands.
    static func corrected(_ edid: [UInt8], panel: DisplaySize) -> [UInt8]? {
        guard edid.count >= 128, edid.count % 128 == 0, hasValidChecksums(edid),
              timingSize(edid, at: 54) == panel
        else { return nil }
        var result = edid

        if edid[21] > 0, edid[22] > 0, isWrongShape(Int(edid[21]), Int(edid[22]), panel) {
            result[22] = UInt8(clamping: height(for: Int(edid[21]), panel))
        }

        var timings = stride(from: 54, to: 126, by: 18).map { $0 }
        let extensionBlocks = stride(from: 128, to: edid.count, by: 128)
            // CTA-861, where the native flags are.
            .filter { edid[$0] == 0x02 && edid[$0 + 2] >= 4 && edid[$0 + 2] < 127 }
        for block in extensionBlocks {
            let timingsStart = block + Int(edid[block + 2])
            var position = block + 4
            while position < timingsStart {
                let length = Int(edid[position] & 0x1F)
                guard position + length < timingsStart else { return nil }
                if edid[position] >> 5 == 2, length > 0 {
                    // Video formats; 129…192 are 1…64 with the native flag.
                    for index in (position + 1)...(position + length) where (129...192).contains(edid[index]) {
                        result[index] = edid[index] & 0x7F
                    }
                }
                position += length + 1
            }
            timings += stride(from: timingsStart, through: block + 127 - 18, by: 18)
        }

        for timing in timings where timingSize(edid, at: timing) == panel {
            let width = Int(edid[timing + 12]) | Int(edid[timing + 14] >> 4) << 8
            let oldHeight = Int(edid[timing + 13]) | Int(edid[timing + 14] & 0x0F) << 8
            guard width > 0, oldHeight > 0, isWrongShape(width, oldHeight, panel) else { continue }
            let newHeight = min(height(for: width, panel), 0xFFF)
            result[timing + 13] = UInt8(newHeight & 0xFF)
            result[timing + 14] = edid[timing + 14] & 0xF0 | UInt8(newHeight >> 8)
        }

        // How many of the detailed timings, counted from the first, are native.
        let nativeTimings = timings.prefix { timingSize(edid, at: $0) == panel || timingSize(edid, at: $0) == nil }
            .filter { timingSize(edid, at: $0) != nil }.count
        for block in extensionBlocks {
            result[block + 3] = edid[block + 3] & 0xF0 | UInt8(min(nativeTimings, 0x0F))
        }

        guard result != edid else { return nil }
        for block in stride(from: 0, to: result.count, by: 128) {
            let sum = result[block..<block + 127].reduce(UInt8(0), &+)
            result[block + 127] = 0 &- sum
        }
        return result
    }

    /// Nil for a descriptor that isn't a timing.
    private static func timingSize(_ edid: [UInt8], at offset: Int) -> DisplaySize? {
        guard edid[offset] != 0 || edid[offset + 1] != 0 else { return nil }
        return DisplaySize(
            width: Int(edid[offset + 2]) | Int(edid[offset + 4] >> 4) << 8,
            height: Int(edid[offset + 5]) | Int(edid[offset + 7] >> 4) << 8
        )
    }

    private static func height(for width: Int, _ panel: DisplaySize) -> Int {
        Int((Double(width) * Double(panel.height) / Double(panel.width)).rounded())
    }

    /// Whole centimetres are rounded a lot, hence the tolerance.
    private static func isWrongShape(_ width: Int, _ height: Int, _ panel: DisplaySize) -> Bool {
        abs(Double(width) / Double(height) * Double(panel.height) / Double(panel.width) - 1) > 0.08
    }

    private static func hasValidChecksums(_ edid: [UInt8]) -> Bool {
        stride(from: 0, to: edid.count, by: 128).allSatisfy { edid[$0..<$0 + 128].reduce(UInt8(0), &+) == 0 }
    }

    private static func isEDID(_ edid: [UInt8], of display: DisplayInfo) -> Bool {
        guard edid.count >= 128 else { return false }
        let serial = (0..<4).reduce(UInt32(0)) { $0 | UInt32(edid[12 + $1]) << (8 * UInt32($1)) }
        return UInt32(edid[8]) << 8 | UInt32(edid[9]) == display.vendorNumber
            && UInt32(edid[10]) | UInt32(edid[11]) << 8 == display.modelNumber
            && serial == display.serialNumber
    }

    // MARK: - IOKit

    private typealias Create = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias CopyEDID = @convention(c) (CFTypeRef, UnsafeMutablePointer<Unmanaged<CFData>?>) -> IOReturn
    /// Mode 1 uses the given EDID, mode 0 the monitor's own.
    private typealias SetVirtualEDID = @convention(c) (CFTypeRef, UInt32, CFData?) -> IOReturn
    private typealias Symbols = (create: Create, copyEDID: CopyEDID, setVirtualEDID: SetVirtualEDID)

    private static let symbols: Symbols? = {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let create = dlsym(handle, "IOAVServiceCreateWithService"),
              let copyEDID = dlsym(handle, "IOAVServiceCopyEDID"),
              let setVirtualEDID = dlsym(handle, "IOAVServiceSetVirtualEDIDMode")
        else { return nil }
        return (
            unsafeBitCast(create, to: Create.self),
            unsafeBitCast(copyEDID, to: CopyEDID.self),
            unsafeBitCast(setVirtualEDID, to: SetVirtualEDID.self)
        )
    }()

    private static func externalServices(_ symbols: Symbols) -> [(service: CFTypeRef, edid: [UInt8]?)] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator
        ) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var result: [(service: CFTypeRef, edid: [UInt8]?)] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard IORegistryEntryCreateCFProperty(
                entry, "Location" as CFString, kCFAllocatorDefault, 0
            )?.takeRetainedValue() as? String == "External",
                  let service = symbols.create(kCFAllocatorDefault, entry)?.takeRetainedValue()
            else { continue }
            var data: Unmanaged<CFData>?
            let status = symbols.copyEDID(service, &data)
            let edid = data?.takeRetainedValue() as Data?
            result.append((service, status == kIOReturnSuccess ? edid.map { [UInt8]($0) } : nil))
        }
        return result
    }
}
