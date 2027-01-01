import ColorSync
import CoreGraphics
import Foundation

/// An ICC profile made by measuring a monitor, read from a file the user
/// picked: an .icc or .icm, or the .zip DisplayCAL packs its results in.
struct ColorProfile {

    enum ImportError: LocalizedError {
        case unreadable
        case noneInArchive
        case severalInArchive
        case notForDisplays
        case notApplied

        var errorDescription: String? {
            switch self {
            case .unreadable: return "This file isn’t a color profile Tide can read."
            case .noneInArchive: return "There’s no .icc or .icm color profile in this archive."
            case .severalInArchive:
                return "This archive holds more than one color profile. Unzip it and import the one you want."
            case .notForDisplays: return "This color profile isn’t for a display."
            case .notApplied: return "macOS didn’t accept this color profile for the display."
            }
        }
    }

    let name: String
    private let profile: ColorSyncProfile

    init(contentsOf url: URL) throws {
        if url.pathExtension.lowercased() == "zip" {
            self = try Self.fromArchive(url)
        } else {
            try self.init(data: Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent)
        }
    }

    private init(data: Data, name: String) throws {
        guard let profile = ColorSyncProfileCreate(data as CFData, nil)?.takeRetainedValue(),
              ColorSyncProfileVerify(profile, nil, nil)
        else { throw ImportError.unreadable }
        // Device class and colour space, read from the file itself:
        // ColorSync hands the header back with its bytes swapped.
        guard data.dropFirst(12).prefix(8).elementsEqual("mntrRGB ".utf8) else { throw ImportError.notForDisplays }
        self.name = name
        self.profile = profile
    }

    private static func fromArchive(_ url: URL) throws -> ColorProfile {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("TideProfile-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }

        // bsdtar reads zips too. Unlike ditto it can take out just the
        // profiles, and it refuses paths that lead out of the folder.
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xf", url.path, "-C", folder.path, "--include", "*.[iI][cC][cCmM]"]
        tar.standardError = FileHandle.nullDevice
        try tar.run()
        tar.waitUntilExit()

        let found = (files.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?
            .compactMap { $0 as? URL } ?? [])
            .filter { file in
                // "._" files are what macOS zips put next to the real ones.
                !file.lastPathComponent.hasPrefix("._")
                    && (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            }
        guard let file = found.first else { throw ImportError.noneInArchive }
        guard found.count == 1 else { throw ImportError.severalInArchive }
        return try ColorProfile(contentsOf: file)
    }

    // MARK: - What's in it

    /// Whether the profile says it was made for another model. Most say
    /// nothing, which isn't a reason to warn.
    func isForAnotherModel(than info: DisplayInfo) -> Bool {
        guard let tag = ColorSyncProfileCopyTag(profile, "mmod" as CFString)?.takeRetainedValue() as Data?,
              tag.count >= 16
        else { return false }
        func number(at offset: Int) -> UInt32 {
            tag.dropFirst(offset).prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
        }
        let vendor = number(at: 8), model = number(at: 12)
        return vendor != 0 && (vendor != info.vendorNumber || model != info.modelNumber)
    }

    private static let tableTags = ["A2B0", "A2B1", "A2B2", "B2A0", "B2A1", "B2A2"]
    private static let matrixTags = ["rXYZ", "gXYZ", "bXYZ", "rTRC", "gTRC", "bTRC"]

    /// The profile without its 3D lookup tables, or nil if it has none or
    /// describes the display in no other way. The calibration curves and
    /// the measured primaries stay.
    private var withoutLookupTables: ColorSyncProfile? {
        func has(_ tag: String) -> Bool { ColorSyncProfileContainsTag(profile, tag as CFString) }
        guard Self.tableTags.contains(where: has), Self.matrixTags.allSatisfy(has),
              let copy = ColorSyncProfileCreateMutableCopy(profile)?.takeRetainedValue()
        else { return nil }
        for tag in Self.tableTags where has(tag) { ColorSyncProfileRemoveTag(copy, tag as CFString) }
        return copy
    }

    // MARK: - Installing

    /// Saves the profile where macOS keeps the user's own ones, so it also
    /// shows up in System Settings, and returns the saved file.
    func install(simplified: Bool, in folder: URL = Self.userFolder) throws -> URL {
        let simple = simplified ? withoutLookupTables : nil
        guard let data = ColorSyncProfileCopyData(simple ?? profile, nil)?.takeRetainedValue() as Data? else {
            throw ImportError.unreadable
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Marked as Tide's, so it can't replace a file the user put there.
        let suffix = simple == nil ? "Tide" : "Tide, simplified"
        let url = folder.appendingPathComponent("\(name) (\(suffix)).icc")
        try data.write(to: url, options: .atomic)
        return url
    }

    static let userFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/ColorSync/Profiles")
}

/// Which profile macOS uses for a display. macOS remembers the choice, and
/// it holds whether or not Tide is running.
enum DisplayProfile {

    /// The profile chosen over the display's own one; nil for none.
    static func custom(for id: CGDirectDisplayID) -> URL? {
        guard let devices = deviceInfo(id),
              let custom = url(in: devices, kColorSyncCustomProfiles)
        else { return nil }
        // System Settings "goes back" by choosing the display's own
        // profile rather than by clearing the choice.
        return custom == url(in: devices, kColorSyncFactoryProfiles) ? nil : custom
    }

    /// nil goes back to the display's own profile.
    @discardableResult
    static func setCustom(_ url: URL?, for id: CGDirectDisplayID) -> Bool {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return false }
        let choice: [CFString: Any] = [
            kColorSyncDeviceDefaultProfileID.takeUnretainedValue(): url.map { $0 as CFURL } ?? kCFNull as Any,
            kColorSyncProfileUserScope.takeUnretainedValue(): kCFPreferencesCurrentUser
        ]
        return ColorSyncDeviceSetCustomProfiles(
            kColorSyncDisplayDeviceClass.takeUnretainedValue(), uuid, choice as CFDictionary
        )
    }

    private static func deviceInfo(_ id: CGDirectDisplayID) -> [String: Any]? {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return ColorSyncDeviceCopyDeviceInfo(kColorSyncDisplayDeviceClass.takeUnretainedValue(), uuid)?
            .takeRetainedValue() as? [String: Any]
    }

    /// Custom profiles are listed by id as plain URLs, the display's own
    /// ones as dictionaries with the URL inside.
    private static func url(in info: [String: Any], _ list: Unmanaged<CFString>) -> URL? {
        guard let profiles = info[list.takeUnretainedValue() as String] as? [String: Any] else { return nil }
        let defaultKey = kColorSyncDeviceDefaultProfileID.takeUnretainedValue() as String
        let id = profiles[defaultKey] as? String ?? "1"
        let entry = profiles[id] ?? profiles.values.first { !($0 is String) }
        if let details = entry as? [String: Any] {
            return details[kColorSyncDeviceProfileURL.takeUnretainedValue() as String] as? URL
        }
        return entry as? URL
    }
}
