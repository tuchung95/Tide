import CoreGraphics
import Foundation

/// Keeps the pointer visible on a monitor that mirrors a VirtualDisplay.
///
/// The window server can draw the pointer into the picture ("software") or
/// leave it to a separate layer in the display hardware. It moves to the
/// hardware one whenever the real mouse moves, and on Apple Silicon that
/// layer often doesn't reach a mirroring monitor: the pointer is simply
/// gone until something changes its shape.
///
/// A recording that includes the pointer needs it in the picture, so as
/// long as one runs the window server sticks to software. This is such a
/// recording, as small and slow as it gets, and thrown away unseen. It
/// needs the Screen Recording permission, and macOS shows its recording
/// indicator for it.
///
/// `CGDisplayStream` is looked up at runtime because recent SDKs no longer
/// let Swift call it, though it still ships.
final class SoftwareCursor {

    /// Without the permission the recording never starts.
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    let startedAt = Date()
    private let stream: AnyObject
    private let interest = Interest()

    /// Whether anyone still cares that the stream has ended. Main thread only.
    private final class Interest {
        var onStop: (() -> Void)?
    }

    /// - Parameter onStop: called on the main thread if macOS or the user
    ///   ends the recording, but not when this object goes away.
    init?(on displayID: CGDirectDisplayID, onStop: @escaping () -> Void) {
        guard Self.isAllowed, let symbols = Symbols.shared else { return nil }

        let interest = interest
        let handler: Symbols.Handler = { status, _, _, _ in
            guard status == Self.stoppedStatus else { return }
            interest.onStop?()
            interest.onStop = nil
        }
        guard let stream = symbols.create(
            displayID, 16, 16, Self.pixelFormat,
            [symbols.showCursorKey: true, symbols.minimumFrameTimeKey: 1.0] as CFDictionary,
            .main, handler
        )?.takeRetainedValue(),
              symbols.start(stream) == CGError.success.rawValue
        else { return nil }

        self.stream = stream
        interest.onStop = onStop
    }

    deinit {
        interest.onStop = nil
        _ = Symbols.shared?.stop(stream)
    }

    /// kCGDisplayStreamFrameStatusStopped
    private static let stoppedStatus: Int32 = 3
    /// 'BGRA'
    private static let pixelFormat: Int32 = 0x42475241

    private struct Symbols {
        typealias Handler = @convention(block) (Int32, UInt64, UnsafeRawPointer?, UnsafeRawPointer?) -> Void
        typealias Create = @convention(c) (
            CGDirectDisplayID, Int, Int, Int32, CFDictionary?, DispatchQueue, Handler
        ) -> Unmanaged<AnyObject>?
        typealias Control = @convention(c) (AnyObject) -> Int32

        let create: Create
        let start: Control
        let stop: Control
        let showCursorKey: CFString
        let minimumFrameTimeKey: CFString

        static let shared: Symbols? = {
            guard let library = dlopen(
                "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY
            ),
                  let create = dlsym(library, "CGDisplayStreamCreateWithDispatchQueue"),
                  let start = dlsym(library, "CGDisplayStreamStart"),
                  let stop = dlsym(library, "CGDisplayStreamStop"),
                  let showCursor = dlsym(library, "kCGDisplayStreamShowCursor"),
                  let minimumFrameTime = dlsym(library, "kCGDisplayStreamMinimumFrameTime")
            else { return nil }
            return Symbols(
                create: unsafeBitCast(create, to: Create.self),
                start: unsafeBitCast(start, to: Control.self),
                stop: unsafeBitCast(stop, to: Control.self),
                showCursorKey: showCursor.assumingMemoryBound(to: CFString.self).pointee,
                minimumFrameTimeKey: minimumFrameTime.assumingMemoryBound(to: CFString.self).pointee
            )
        }()
    }
}
