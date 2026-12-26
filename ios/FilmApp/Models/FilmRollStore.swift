import Combine
import Foundation
import UserNotifications

// =============================================================================
// Persistent Film Roll, Camera State, Lab Queue & Exposure Notebook Store
// Complies with SPEC Sections 3, 4, 5, 8:
// - Crash/restart resilient (atomic disk writes on every mechanical action)
// - Strictly prevents reviewing undeveloped frames or re-shooting exposed frames
// - Opening back mid-roll permanently burns frames near the film gate
// =============================================================================

public enum CameraBodyType: String, Codable, CaseIterable, Identifiable {
    case slrManual = "slr_manual"
    case pnsFixed35 = "pns_fixed_35"
    case pnsZoom = "pns_zoom"

    public var id: String { rawValue }
}

public enum RollStatus: String, Codable {
    case loaded = "loaded"          // Currently inside camera
    case rewound = "rewound"        // Rewound & unloaded, ready for Lab
    case developing = "developing"  // Submitted to Lab, waiting for develop timer
    case developed = "developed"    // Developed & viewable in Vault (scans, negative strip, notebook)
}

public enum LabWaitPreference: String, Codable, CaseIterable, Identifiable {
    case fast1Min = "fast_1min"
    case realistic2Hours = "realistic_2h"

    public var id: String { rawValue }

    public var delaySeconds: TimeInterval {
        switch self {
        case .fast1Min: return 60.0
        case .realistic2Hours: return 7200.0
        }
    }
}

public struct LatentFrame: Codable, Identifiable, Equatable {
    public let id: String
    public let frameNumber: Int
    public let capturedAt: Date
    public var rawFileNames: [String]          // >1 when Multiple Exposure was used!
    public var depthFileName: String?
    public let cameraBody: CameraBodyType
    public let lensID: String
    public let focalLengthMM: Double
    public let apertureVirtual: Double
    public let shutterVirtualSeconds: Double
    public let dialISO: Double
    public let ev100Scene: Double
    public let deltaStop: Double
    public let sceneKelvin: Double
    public let focusDistanceM: Double
    public let measuredDistanceM: Double?
    public let flashFired: Bool
    public let gyroMotionX: Float
    public let gyroMotionY: Float
    public let lensCapWasOn: Bool
    public let filmSlipped: Bool
    public let dateBackStamp: String?
    public let panoramaMask: Bool
    public var backOpenedLightLeakEV: Double   // 0 unless back was opened before rewind!
    public var developedJPEGName: String? = nil
    public var developedTIFFName: String? = nil
    public var developedNegativeName: String? = nil
    public var developDurationMs: Double? = nil
    public var opticalFilterID: String? = nil
    public var meteringMode: String? = nil
    public var isStarred: Bool? = nil
    public var frameNote: String? = nil

    public var isMultipleExposure: Bool { rawFileNames.count > 1 }
    public var starred: Bool { isStarred ?? false }
}

public struct FilmRoll: Codable, Identifiable, Equatable {
    public let id: String
    public let filmID: String
    public let filmDisplayName: String
    public let isoTrue: Double
    public let dxISO: Double
    public let totalExposures: Int             // 24 or 36
    public let loadedAt: Date
    public let loadedInBody: CameraBodyType
    public var status: RollStatus
    public var currentFrameIndex: Int          // 0..totalExposures
    public var isWound: Bool                   // False until film advance lever completes throw (SLR)
    public var isRewound: Bool
    public var rewindProgress: Double          // 0.0 .. 1.0
    public var leaderSlipped: Bool             // Real film-loading mistake: shots stay unadvanced!
    public var frames: [LatentFrame]

    // Lab configuration
    public var processMode: LabProcessMode
    public var outputMode: LabOutputMode
    public var bwContrastGrade: Double
    public var submittedToLabAt: Date?
    public var readyAt: Date?
    public var developedAt: Date?
    public var contactSheetFileName: String?
    public var customTitle: String? = nil
    public var rollNotes: String? = nil

    public var displayTitle: String {
        if let trimmed = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
            return trimmed
        }
        return filmDisplayName
    }

    public var starredFrames: [LatentFrame] {
        frames.filter { $0.starred }
    }

    public var starredCount: Int {
        starredFrames.count
    }
}

public struct PersistedVaultState: Codable {
    public var activeRollByBody: [String: String]   // CameraBodyType.rawValue -> FilmRoll.id
    public var rolls: [FilmRoll]
    public var calibrations: [String: FilmCalibrationOverride]
}

public final class FilmRollStore: ObservableObject {
    public static let shared = FilmRollStore()

    @Published public private(set) var rolls: [FilmRoll] = []
    @Published public private(set) var activeRollByBody: [String: String] = [:]
    @Published public private(set) var calibrations: [String: FilmCalibrationOverride] = [:]

    public let vaultDirectoryURL: URL
    public let rollsDirectoryURL: URL
    private let stateFileURL: URL
    private let fileManager: FileManager

    public init(baseDirectory: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let docs = baseDirectory ?? fileManager.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.vaultDirectoryURL = docs.appendingPathComponent("FilmVault", isDirectory: true)
        self.rollsDirectoryURL = vaultDirectoryURL.appendingPathComponent("Rolls", isDirectory: true)
        self.stateFileURL = vaultDirectoryURL.appendingPathComponent("vault_state.json")
        try? fileManager.createDirectory(at: rollsDirectoryURL, withIntermediateDirectories: true)
        loadFromDisk()
    }

    public func activeRoll(for body: CameraBodyType) -> FilmRoll? {
        guard let rollID = activeRollByBody[body.rawValue] else { return nil }
        return rolls.first { $0.id == rollID }
    }

    public func rollDirectory(for rollID: String) -> URL {
        let dir = rollsDirectoryURL.appendingPathComponent(rollID, isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public func rawDirectory(for rollID: String) -> URL {
        let dir = rollDirectory(for: rollID).appendingPathComponent("raw", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public func scansDirectory(for rollID: String) -> URL {
        let dir = rollDirectory(for: rollID).appendingPathComponent("scans", isDirectory: true)
        try? fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Mechanical Roll Operations (Atomic Persistence on Every Action)

    @discardableResult
    public func loadNewRoll(
        profile: FilmProfile,
        exposures: Int,
        into body: CameraBodyType,
        simulateLeaderSlip: Bool = false
    ) -> FilmRoll {
        let rollID = "roll_\(Self.timestampTag())_\(profile.id)"
        let autoWind = (body != .slrManual)
        let roll = FilmRoll(
            id: rollID,
            filmID: profile.id,
            filmDisplayName: profile.display_name,
            isoTrue: profile.iso_true.value,
            dxISO: profile.dxISO,
            totalExposures: exposures,
            loadedAt: Date(),
            loadedInBody: body,
            status: .loaded,
            currentFrameIndex: 0,
            isWound: autoWind,
            isRewound: false,
            rewindProgress: 0.0,
            leaderSlipped: simulateLeaderSlip,
            frames: [],
            processMode: .normal,
            outputMode: profile.isSlide ? .scanWarm : .print,
            bwContrastGrade: 2.5,
            submittedToLabAt: nil,
            readyAt: nil,
            developedAt: nil,
            contactSheetFileName: nil
        )
        rolls.insert(roll, at: 0)
        activeRollByBody[body.rawValue] = roll.id
        _ = rawDirectory(for: roll.id)
        saveToDisk()
        AppLogger.shared.info("Vault", "Loaded \(profile.display_name) (\(exposures) exp) into \(body.rawValue), slip=\(simulateLeaderSlip)")
        return roll
    }

    public func windSLRFilm(for body: CameraBodyType, multipleExposureActive: Bool) -> Bool {
        guard let idx = activeRollIndex(for: body) else { return false }
        guard rolls[idx].status == .loaded, !rolls[idx].isRewound else { return false }
        guard rolls[idx].currentFrameIndex < rolls[idx].totalExposures || multipleExposureActive else { return false }
        rolls[idx].isWound = true
        saveToDisk()
        return true
    }

    /// Records a newly exposed RAW DNG frame (or appends to existing frame on multiple exposure).
    public func recordExposure(
        for body: CameraBodyType,
        frame: LatentFrame,
        multipleExposureActive: Bool
    ) {
        guard let idx = activeRollIndex(for: body) else { return }
        if multipleExposureActive, let lastIdx = rolls[idx].frames.indices.last {
            rolls[idx].frames[lastIdx].rawFileNames.append(contentsOf: frame.rawFileNames)
        } else if rolls[idx].leaderSlipped {
            // Film slipped off take-up spool: film never advances, exposures pile onto frame 0!
            if rolls[idx].frames.isEmpty {
                rolls[idx].frames.append(frame)
            } else {
                rolls[idx].frames[0].rawFileNames.append(contentsOf: frame.rawFileNames)
            }
        } else {
            rolls[idx].frames.append(frame)
            rolls[idx].currentFrameIndex += 1
        }

        // SLR requires manual wind before next shot; PnS auto-advances via motor!
        if body == .slrManual {
            rolls[idx].isWound = false
        } else {
            rolls[idx].isWound = rolls[idx].currentFrameIndex < rolls[idx].totalExposures
        }

        saveToDisk()
        AppLogger.shared.info("Vault", "Recorded frame #\(frame.frameNumber) on \(rolls[idx].id) (total=\(rolls[idx].currentFrameIndex)/\(rolls[idx].totalExposures), ME=\(multipleExposureActive))")
    }

    /// Opening the camera back while film is NOT rewound burns/fogs frames near the film gate (SPEC Section 3).
    public func openCameraBackPrematurely(for body: CameraBodyType) -> Int {
        guard let idx = activeRollIndex(for: body) else { return 0 }
        guard !rolls[idx].isRewound, !rolls[idx].frames.isEmpty else { return 0 }

        var foggedCount = 0
        let total = rolls[idx].frames.count
        // Gate + 3 adjacent frames near take-up spool get hit by direct daylight/room light
        let startIdx = max(0, total - 4)
        for fIdx in startIdx..<total {
            let distanceFromGate = total - 1 - fIdx
            let leakEV = max(1.5, 4.8 - Double(distanceFromGate) * 0.9)
            rolls[idx].frames[fIdx].backOpenedLightLeakEV = max(rolls[idx].frames[fIdx].backOpenedLightLeakEV, leakEV)
            foggedCount += 1
        }
        saveToDisk()
        AppLogger.shared.warn("Vault", "Camera back opened mid-roll on \(rolls[idx].id)! Permanently fogged \(foggedCount) frames.")
        return foggedCount
    }

    public func advanceRewind(for body: CameraBodyType, deltaProgress: Double) -> Bool {
        guard let idx = activeRollIndex(for: body) else { return false }
        rolls[idx].rewindProgress = min(1.0, max(0.0, rolls[idx].rewindProgress + deltaProgress))
        if rolls[idx].rewindProgress >= 1.0 {
            rolls[idx].isRewound = true
            rolls[idx].isWound = false
        }
        saveToDisk()
        return rolls[idx].isRewound
    }

    public func unloadRewoundRoll(for body: CameraBodyType) -> FilmRoll? {
        guard let idx = activeRollIndex(for: body) else { return nil }
        guard rolls[idx].isRewound else { return nil }
        rolls[idx].status = .rewound
        activeRollByBody.removeValue(forKey: body.rawValue)
        let unloaded = rolls[idx]
        saveToDisk()
        AppLogger.shared.info("Vault", "Unloaded rewound roll \(unloaded.id) -> ready for Lab")
        return unloaded
    }

    // MARK: - Lab Operations

    public func submitRollToLab(
        rollID: String,
        processMode: LabProcessMode,
        outputMode: LabOutputMode,
        bwContrastGrade: Double,
        waitPreference: LabWaitPreference
    ) {
        guard let idx = rolls.firstIndex(where: { $0.id == rollID }) else { return }
        guard rolls[idx].isRewound else { return }
        let now = Date()
        let ready = now.addingTimeInterval(waitPreference.delaySeconds)
        rolls[idx].status = .developing
        rolls[idx].processMode = processMode
        rolls[idx].outputMode = outputMode
        rolls[idx].bwContrastGrade = bwContrastGrade
        rolls[idx].submittedToLabAt = now
        rolls[idx].readyAt = ready
        saveToDisk()
        scheduleLabNotification(roll: rolls[idx], delay: waitPreference.delaySeconds)
        AppLogger.shared.info("Lab", "Submitted \(rollID) (\(processMode.rawValue), \(outputMode.rawValue), wait=\(waitPreference.rawValue))")
    }

    public func markRollDeveloped(
        rollID: String,
        updatedFrames: [LatentFrame],
        contactSheetFileName: String?
    ) {
        guard let idx = rolls.firstIndex(where: { $0.id == rollID }) else { return }
        rolls[idx].frames = updatedFrames
        rolls[idx].contactSheetFileName = contactSheetFileName
        rolls[idx].status = .developed
        rolls[idx].developedAt = Date()
        saveToDisk()
        AppLogger.shared.info("Lab", "Roll \(rollID) development completed (\(updatedFrames.count) frames)")
    }

    @discardableResult
    public func updateRollLabSettings(
        rollID: String,
        processMode: LabProcessMode,
        outputMode: LabOutputMode,
        bwContrastGrade: Double
    ) -> FilmRoll? {
        guard let idx = rolls.firstIndex(where: { $0.id == rollID }) else { return nil }
        rolls[idx].processMode = processMode
        rolls[idx].outputMode = outputMode
        rolls[idx].bwContrastGrade = bwContrastGrade
        saveToDisk()
        return rolls[idx]
    }

    public func markFrameTIFFExported(rollID: String, frameID: String, tiffFileName: String) {
        guard let rIdx = rolls.firstIndex(where: { $0.id == rollID }),
              let fIdx = rolls[rIdx].frames.firstIndex(where: { $0.id == frameID }) else { return }
        rolls[rIdx].frames[fIdx].developedTIFFName = tiffFileName
        saveToDisk()
    }

    public func saveCalibration(_ override: FilmCalibrationOverride) {
        calibrations[override.filmID] = override
        saveToDisk()
    }

    // MARK: - Vault Metadata, Starring & Roll Management

    public func updateRollMetadata(rollID: String, customTitle: String?, notes: String?) {
        guard let idx = rolls.firstIndex(where: { $0.id == rollID }) else { return }
        let cleanedTitle = customTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)
        rolls[idx].customTitle = (cleanedTitle?.isEmpty == true) ? nil : cleanedTitle
        rolls[idx].rollNotes = (cleanedNotes?.isEmpty == true) ? nil : cleanedNotes
        saveToDisk()
    }

    public func toggleFrameStar(rollID: String, frameID: String) {
        guard let rIdx = rolls.firstIndex(where: { $0.id == rollID }),
              let fIdx = rolls[rIdx].frames.firstIndex(where: { $0.id == frameID }) else { return }
        let next = !(rolls[rIdx].frames[fIdx].isStarred ?? false)
        rolls[rIdx].frames[fIdx].isStarred = next
        saveToDisk()
    }

    public func updateFrameNote(rollID: String, frameID: String, note: String?) {
        guard let rIdx = rolls.firstIndex(where: { $0.id == rollID }),
              let fIdx = rolls[rIdx].frames.firstIndex(where: { $0.id == frameID }) else { return }
        let cleaned = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        rolls[rIdx].frames[fIdx].frameNote = (cleaned?.isEmpty == true) ? nil : cleaned
        saveToDisk()
    }

    public func deleteRoll(rollID: String) {
        guard let idx = rolls.firstIndex(where: { $0.id == rollID }) else { return }
        guard rolls[idx].status != .loaded else { return }
        let dir = rollsDirectoryURL.appendingPathComponent(rollID, isDirectory: true)
        rolls.remove(at: idx)
        try? fileManager.removeItem(at: dir)
        saveToDisk()
        AppLogger.shared.info("Vault", "Deleted roll \(rollID)")
    }

    // MARK: - Backup & Restore Entire FilmVault (7-Day Free Apple ID Protection)

    public func exportVaultBackupZip() throws -> URL {
        let storage = StorageManager.shared
        storage.ensureDirectories()
        let zipName = "FilmApp_FullVault_\(Self.timestampTag()).zip"
        let zipURL = storage.backupsURL.appendingPathComponent(zipName)
        try SimpleZipArchive.createStoreZip(fromDirectory: vaultDirectoryURL, rootPrefix: "FilmVault", to: zipURL)
        return zipURL
    }

    public func importVaultBackupZip(from zipURL: URL) throws -> Int {
        let docs = vaultDirectoryURL.deletingLastPathComponent()
        let count = try SimpleZipArchive.extractStoreZip(from: zipURL, toDirectory: docs)
        loadFromDisk()
        return count
    }

    // MARK: - Persistence Helpers

    private func activeRollIndex(for body: CameraBodyType) -> Int? {
        guard let rollID = activeRollByBody[body.rawValue] else { return nil }
        return rolls.firstIndex { $0.id == rollID }
    }

    public func saveToDisk() {
        let state = PersistedVaultState(
            activeRollByBody: activeRollByBody,
            rolls: rolls,
            calibrations: calibrations
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(state) {
            try? fileManager.createDirectory(at: vaultDirectoryURL, withIntermediateDirectories: true)
            try? data.write(to: stateFileURL, options: .atomic)
        }
    }

    public func loadFromDisk() {
        guard let data = try? Data(contentsOf: stateFileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let state = try? decoder.decode(PersistedVaultState.self, from: data) {
            self.activeRollByBody = state.activeRollByBody
            self.rolls = state.rolls
            self.calibrations = state.calibrations
        }
    }

    private func scheduleLabNotification(roll: FilmRoll, delay: TimeInterval) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "FilmApp Lab"
            content.body = "\(roll.filmDisplayName) (\(roll.frames.count) exp) đã tráng xong!"
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(5.0, delay), repeats: false)
            let req = UNNotificationRequest(identifier: "lab_\(roll.id)", content: content, trigger: trigger)
            center.add(req, withCompletionHandler: nil)
        }
    }

    private static func timestampTag() -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyyMMdd_HHmmss"
        return df.string(from: Date())
    }
}
