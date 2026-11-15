import Foundation

/// How much room is left on the drive holding a file or folder.
nonisolated enum VolumeSpace {
    /// Free bytes on the volume holding `url`, or nil when it can't be read.
    static func freeBytes(at url: URL) -> Int64? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: keys) else { return nil }
        return freeBytes(importantUsage: values.volumeAvailableCapacityForImportantUsage,
                         available: values.volumeAvailableCapacity.map(Int64.init))
    }

    /// macOS reports two figures. "Important usage" counts space the system can reclaim on APFS, so
    /// it is the better one there, but it is always 0 on exFAT and FAT drives. The plain figure is
    /// right on those. Whichever is larger is the space a copy can really use.
    static func freeBytes(importantUsage: Int64?, available: Int64?) -> Int64? {
        switch (importantUsage, available) {
        case (let important?, let plain?): return max(important, plain)
        case (let important?, nil): return important
        case (nil, let plain?): return plain
        case (nil, nil): return nil
        }
    }
}
