import Foundation
import Testing
@testable import Auto

struct VolumeSpaceTests {
    @Test func exFATDriveUsesThePlainFigure() {
        // What macOS reports for an exFAT drive with 262 GB free.
        #expect(VolumeSpace.freeBytes(importantUsage: 0, available: 262_281_494_528) == 262_281_494_528)
    }

    @Test func apfsDriveCountsReclaimableSpace() {
        #expect(VolumeSpace.freeBytes(importantUsage: 5_278_863_360, available: 5_152_415_744) == 5_278_863_360)
    }

    @Test func oneFigureAloneIsUsedAndNoneIsUnknown() {
        #expect(VolumeSpace.freeBytes(importantUsage: 10, available: nil) == 10)
        #expect(VolumeSpace.freeBytes(importantUsage: nil, available: 20) == 20)
        #expect(VolumeSpace.freeBytes(importantUsage: nil, available: nil) == nil)
    }

    @Test func readsTheStartupDisk() {
        #expect((VolumeSpace.freeBytes(at: FileManager.default.temporaryDirectory) ?? 0) > 0)
    }
}
