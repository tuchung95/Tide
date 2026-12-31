import CoreGraphics
import Foundation
import ObjectiveC

/// A display that exists only in the window server, used as the canvas for
/// HiDPI on monitors macOS won't offer it for.
///
/// macOS draws at 2x only in modes it considers HiDPI, and for a 1080p or
/// 1440p monitor it offers none at a usable size. So a virtual display with
/// twice the pixels is created, the desktop is drawn on that at 2x, and the
/// real monitor mirrors it — the GPU scales the picture back down.
///
/// `CGVirtualDisplay` and friends ship inside CoreGraphics but are missing
/// from its headers, hence the runtime lookups. The display lives exactly
/// as long as this object: releasing it, or the app quitting or crashing,
/// takes it away and leaves the monitor showing its own picture again.
final class VirtualDisplay {

    let id: CGDirectDisplayID
    private let display: AnyObject

    /// - Parameter size: what the desktop should look like, in points; the
    ///   display gets twice as many pixels each way.
    init?(name: String, size: DisplaySize, refreshRate: Double, millimeters: CGSize, serial: UInt32) {
        guard Self.isAvailable,
              let descriptorClass = NSClassFromString("CGVirtualDisplayDescriptor") as? NSObject.Type,
              let settingsClass = NSClassFromString("CGVirtualDisplaySettings") as? NSObject.Type
        else { return nil }

        let descriptor = descriptorClass.init()
        descriptor.setValue(name, forKey: "name")
        descriptor.setValue(size.width * 2, forKey: "maxPixelsWide")
        descriptor.setValue(size.height * 2, forKey: "maxPixelsHigh")
        descriptor.setValue(NSValue(size: millimeters), forKey: "sizeInMillimeters")
        descriptor.setValue(Self.vendorID, forKey: "vendorID")
        descriptor.setValue(1, forKey: "productID")
        descriptor.setValue(serial, forKey: "serialNum")
        descriptor.setValue(DispatchQueue.main, forKey: "queue")
        // sRGB, so colours aren't stretched on their way to the monitor.
        descriptor.setValue(NSValue(point: CGPoint(x: 0.640, y: 0.330)), forKey: "redPrimary")
        descriptor.setValue(NSValue(point: CGPoint(x: 0.300, y: 0.600)), forKey: "greenPrimary")
        descriptor.setValue(NSValue(point: CGPoint(x: 0.150, y: 0.060)), forKey: "bluePrimary")
        descriptor.setValue(NSValue(point: CGPoint(x: 0.3127, y: 0.3290)), forKey: "whitePoint")

        typealias InitDisplay = @convention(c) (AnyObject, Selector, AnyObject) -> Unmanaged<AnyObject>?
        typealias InitMode = @convention(c) (AnyObject, Selector, UInt32, UInt32, Double) -> Unmanaged<AnyObject>?
        typealias Apply = @convention(c) (AnyObject, Selector, AnyObject) -> Bool

        guard let initMode = Self.method("CGVirtualDisplayMode", Self.initModeSelector, as: InitMode.self),
              let initDisplay = Self.method("CGVirtualDisplay", Self.initDisplaySelector, as: InitDisplay.self),
              let apply = Self.method("CGVirtualDisplay", Self.applySelector, as: Apply.self),
              let blankMode = Self.allocate("CGVirtualDisplayMode"),
              // init hands back the +1 that alloc created, so ARC takes it over.
              let mode = initMode(
                  blankMode, Self.initModeSelector, UInt32(size.width), UInt32(size.height), refreshRate
              )?.takeRetainedValue(),
              let blankDisplay = Self.allocate("CGVirtualDisplay"),
              let display = initDisplay(blankDisplay, Self.initDisplaySelector, descriptor)?.takeRetainedValue()
        else { return nil }

        let settings = settingsClass.init()
        settings.setValue(1, forKey: "hiDPI")
        settings.setValue([mode], forKey: "modes")
        guard apply(display, Self.applySelector, settings),
              let id = (display.value(forKey: "displayID") as? NSNumber)?.uint32Value, id != 0
        else { return nil }

        self.display = display
        self.id = id
    }

    /// Checked before anything is touched: setting a key that a future
    /// macOS has renamed would raise an exception Swift can't catch.
    static let isAvailable: Bool = {
        let required: [String: [String]] = [
            "CGVirtualDisplay": ["initWithDescriptor:", "applySettings:", "displayID"],
            "CGVirtualDisplayMode": ["initWithWidth:height:refreshRate:"],
            "CGVirtualDisplaySettings": ["setHiDPI:", "setModes:"],
            "CGVirtualDisplayDescriptor": [
                "setName:", "setMaxPixelsWide:", "setMaxPixelsHigh:", "setSizeInMillimeters:",
                "setVendorID:", "setProductID:", "setSerialNum:", "setQueue:",
                "setRedPrimary:", "setGreenPrimary:", "setBluePrimary:", "setWhitePoint:"
            ]
        ]
        return required.allSatisfy { name, selectors in
            guard let cls = NSClassFromString(name) else { return false }
            return selectors.allSatisfy { class_getInstanceMethod(cls, NSSelectorFromString($0)) != nil }
        }
    }()

    /// Made up; only has to differ from real monitors' ids.
    private static let vendorID: UInt32 = 0x7469
    private static let initDisplaySelector = NSSelectorFromString("initWithDescriptor:")
    private static let initModeSelector = NSSelectorFromString("initWithWidth:height:refreshRate:")
    private static let applySelector = NSSelectorFromString("applySettings:")

    private static func method<T>(_ className: String, _ selector: Selector, as type: T.Type) -> T? {
        guard let cls = NSClassFromString(className),
              let implementation = class_getMethodImplementation(cls, selector)
        else { return nil }
        return unsafeBitCast(implementation, to: type)
    }

    private static func allocate(_ className: String) -> AnyObject? {
        guard let cls = NSClassFromString(className) else { return nil }
        return (cls as AnyObject).perform(NSSelectorFromString("alloc"))?.takeUnretainedValue()
    }
}
