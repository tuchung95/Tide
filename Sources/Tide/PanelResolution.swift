import Foundation
import IOKit

/// The resolution a monitor's panel really has, from the EDID data the
/// display driver publishes in the IORegistry.
///
/// CoreGraphics can't be trusted with this: its "native" flag may sit on
/// 1920×1080, which nearly every monitor accepts, while the panel is
/// something else — a 2520×1680 one, say, whose own mode carries no flag.
///
/// Apple Silicon only, like DDCService: nil elsewhere.
enum PanelResolution {

    static func read(for display: DisplayInfo) -> DisplaySize? {
        for className in ["AppleCLCD2", "IOMobileFramebufferShim"] {
            var iterator: io_iterator_t = 0
            guard IOServiceGetMatchingServices(
                kIOMainPortDefault, IOServiceMatching(className), &iterator
            ) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(iterator) }

            while case let entry = IOIteratorNext(iterator), entry != 0 {
                defer { IOObjectRelease(entry) }
                guard let attributes = IORegistryEntryCreateCFProperty(
                    entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0
                )?.takeRetainedValue() as? [String: Any],
                      let product = attributes["ProductAttributes"] as? [String: Any],
                      (product["ProductID"] as? NSNumber)?.int64Value == Int64(display.modelNumber),
                      (product["LegacyManufacturerID"] as? NSNumber)?.int64Value == Int64(display.vendorNumber),
                      let width = (attributes["NativeFormatHorizontalPixels"] as? NSNumber)?.intValue,
                      let height = (attributes["NativeFormatVerticalPixels"] as? NSNumber)?.intValue,
                      width > 0, height > 0
                else { continue }
                return DisplaySize(width: width, height: height)
            }
        }
        return nil
    }
}
