import Foundation
import Testing
@testable import Auto

struct ExclusiveRenameTests {
    /// Stands in for an exFAT/FAT drive, where the one-step exclusive rename isn't supported.
    private static let unsupported: ExclusiveRename.AtomicRename = { _, _, _, _ in
        errno = ENOTSUP
        return -1
    }

    private func write(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: false, encoding: .utf8)
    }

    private func rename(_ from: URL, to: URL, atomicRename: @escaping ExclusiveRename.AtomicRename) -> Int32 {
        ExclusiveRename.rename(fromDir: AT_FDCWD, from.path, toDir: AT_FDCWD, to.path, atomicRename: atomicRename)
    }

    @Test(arguments: [true, false])
    func movesToAFreeName(supported: Bool) throws {
        let dir = try FixtureCard.makeTempDir("ExclRename"); defer { try? FileManager.default.removeItem(at: dir) }
        let from = dir.appendingPathComponent("a.tmp"), to = dir.appendingPathComponent("a.mov")
        try write("payload", to: from)
        let result = rename(from, to: to, atomicRename: supported ? ExclusiveRename.systemAtomicRename : Self.unsupported)
        #expect(result == 0)
        #expect(try String(contentsOf: to, encoding: .utf8) == "payload")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["a.mov"])
    }

    @Test(arguments: [true, false])
    func neverReplacesAnExistingFile(supported: Bool) throws {
        let dir = try FixtureCard.makeTempDir("ExclRename"); defer { try? FileManager.default.removeItem(at: dir) }
        let from = dir.appendingPathComponent("a.tmp"), to = dir.appendingPathComponent("a.mov")
        try write("new", to: from)
        try write("original", to: to)
        let result = rename(from, to: to, atomicRename: supported ? ExclusiveRename.systemAtomicRename : Self.unsupported)
        #expect(result == EEXIST)
        #expect(try String(contentsOf: to, encoding: .utf8) == "original")
        #expect(try String(contentsOf: from, encoding: .utf8) == "new")
    }

    @Test func failedFallbackLeavesNoPlaceholder() throws {
        let dir = try FixtureCard.makeTempDir("ExclRename"); defer { try? FileManager.default.removeItem(at: dir) }
        let missing = dir.appendingPathComponent("missing.tmp"), to = dir.appendingPathComponent("a.mov")
        let result = rename(missing, to: to, atomicRename: Self.unsupported)
        #expect(result == ENOENT)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    @Test func otherErrorsAreNotRetried() throws {
        let dir = try FixtureCard.makeTempDir("ExclRename"); defer { try? FileManager.default.removeItem(at: dir) }
        let from = dir.appendingPathComponent("a.tmp"), to = dir.appendingPathComponent("a.mov")
        try write("payload", to: from)
        let denied: ExclusiveRename.AtomicRename = { _, _, _, _ in errno = EACCES; return -1 }
        #expect(rename(from, to: to, atomicRename: denied) == EACCES)
        #expect(!FileManager.default.fileExists(atPath: to.path))
    }

    // MARK: Leftover placeholders

    /// The access time `ExclusiveRename` stamps on a placeholder: 15 June 1980, noon UTC.
    private static let mark = 329_918_400
    private static let ordinaryTime = 1_600_000_000
    private static let muchLater = Date().addingTimeInterval(3600)

    /// Writes a file whose modification time is now, with the given access time.
    private func makeFile(_ url: URL, _ text: String, accessed: Int) throws {
        try write(text, to: url)
        var times = [timeval(tv_sec: accessed, tv_usec: 0), timeval(tv_sec: time(nil), tv_usec: 0)]
        #expect(utimes(url.path, &times) == 0)
    }

    @Test func oldMarkedEmptyFileIsRemoved() throws {
        let dir = try FixtureCard.makeTempDir("ExclRename"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("C0001.MP4")
        try makeFile(url, "", accessed: Self.mark)
        #expect(ExclusiveRename.isPlaceholder(dir: AT_FDCWD, url.path))
        ExclusiveRename.removeLeftoverPlaceholder(dir: AT_FDCWD, url.path, now: Self.muchLater)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func freshPlaceholderIsLeftForTheMoveInProgress() throws {
        let dir = try FixtureCard.makeTempDir("ExclRename"); defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("C0001.MP4")
        try makeFile(url, "", accessed: Self.mark)
        ExclusiveRename.removeLeftoverPlaceholder(dir: AT_FDCWD, url.path)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func realFilesAreNeverRemoved() throws {
        let dir = try FixtureCard.makeTempDir("ExclRename"); defer { try? FileManager.default.removeItem(at: dir) }
        let markedWithContent = dir.appendingPathComponent("a.mov"), emptyUnmarked = dir.appendingPathComponent("b.mov")
        try makeFile(markedWithContent, "footage", accessed: Self.mark)
        try makeFile(emptyUnmarked, "", accessed: Self.ordinaryTime)
        for url in [markedWithContent, emptyUnmarked] {
            #expect(!ExclusiveRename.isPlaceholder(dir: AT_FDCWD, url.path))
            ExclusiveRename.removeLeftoverPlaceholder(dir: AT_FDCWD, url.path, now: Self.muchLater)
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    // MARK: Callers on a drive without the one-step rename

    @Test func copyPicksAUniqueNameOrRefuses() throws {
        let dir = try FixtureCard.makeTempDir("ExclRename"); defer { try? FileManager.default.removeItem(at: dir) }
        let partial = dir.appendingPathComponent("p.tmp"), dest = dir.appendingPathComponent("clip.mov")
        try write("original", to: dest)
        try write("new", to: partial)
        #expect(throws: CopyEngine.CopyError.self) {
            try CopyEngine.moveWithoutOverwriting(partial, to: dest, renameOnCollision: false, atomicRename: Self.unsupported)
        }
        let final = try CopyEngine.moveWithoutOverwriting(partial, to: dest, atomicRename: Self.unsupported)
        #expect(final.lastPathComponent == "clip 2.mov")
        #expect(try String(contentsOf: dest, encoding: .utf8) == "original")
        #expect(try String(contentsOf: final, encoding: .utf8) == "new")
    }

    @Test func sidecarIsWrittenOnceAndNeverReplaced() throws {
        let dir = try FixtureCard.makeTempDir("ExclRename"); defer { try? FileManager.default.removeItem(at: dir) }
        let shoot = try ShootFolders.create(name: "Shoot", date: Date(), parent: dir, cardVolumes: [], calendar: .current, layout: .flat)
        let sidecar = try #require(try ShootFolders.readSidecar(in: shoot.folder))
        let second = try FixtureCard.makeTempDir("ExclRename2"); defer { try? FileManager.default.removeItem(at: second) }
        try ShootFolders.writeSidecar(sidecar, in: second, atomicRename: Self.unsupported)
        #expect(try ShootFolders.readSidecar(in: second) == sidecar)
        #expect(throws: ShootError.alreadyAShoot(sidecar.id)) {
            try ShootFolders.writeSidecar(sidecar, in: second, atomicRename: Self.unsupported)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: second.path) == [ShootSidecar.fileName])
    }

    @Test func interruptedSidecarWriteReadsAsNoShoot() throws {
        let dir = try FixtureCard.makeTempDir("ExclRename"); defer { try? FileManager.default.removeItem(at: dir) }
        try makeFile(dir.appendingPathComponent(ShootSidecar.fileName), "", accessed: Self.mark)
        #expect(try ShootFolders.readSidecar(in: dir) == nil)
        #expect(ShootFolders.classify(folder: dir) == .plainFolder)
    }
}
