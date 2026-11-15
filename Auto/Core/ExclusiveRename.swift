import Foundation

/// Moves a file to a name only if that name is free, so an existing file is never replaced.
///
/// APFS and HFS+ can do this in one step (`RENAME_EXCL`). exFAT and FAT drives can't, so there the
/// name is claimed first with an empty placeholder (exclusive create, which every file system does
/// atomically) and the file is then renamed over that placeholder, which is the only thing replaced.
nonisolated enum ExclusiveRename {
    /// The one-step exclusive rename: returns 0, or -1 with `errno` set. Injectable so tests can
    /// stand in for a drive that doesn't support it.
    typealias AtomicRename = @Sendable (_ fromDir: Int32, _ from: String, _ toDir: Int32, _ to: String) -> Int32

    static let systemAtomicRename: AtomicRename = { fromDir, from, toDir, to in
        renameatx_np(fromDir, from, toDir, to, UInt32(RENAME_EXCL))
    }

    /// Renames `from` (relative to `fromDir`) to `to` (relative to `toDir`) only if `to` doesn't exist.
    /// Pass `AT_FDCWD` with absolute paths when there is no directory descriptor.
    /// Returns 0 on success, otherwise the errno: `EEXIST` when the name is taken.
    static func rename(fromDir: Int32, _ from: String, toDir: Int32, _ to: String,
                       atomicRename: AtomicRename = systemAtomicRename) -> Int32 {
        if atomicRename(fromDir, from, toDir, to) == 0 { return 0 }
        let atomicFailure = errno
        guard atomicFailure == ENOTSUP else { return atomicFailure }
        return claimThenRename(fromDir: fromDir, from, toDir: toDir, to)
    }

    // MARK: Drives without RENAME_EXCL

    private static func claimThenRename(fromDir: Int32, _ from: String, toDir: Int32, _ to: String) -> Int32 {
        // Claim the name. This fails with EEXIST if anything is already there.
        let placeholderFD = openat(toDir, to, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard placeholderFD >= 0 else { return errno }
        // Best effort: without the mark the placeholder still works, it just can't be recognised later.
        // futimes takes [access time, modification time]: the mark, and now (the placeholder's age).
        var markTimes = [timeval(tv_sec: placeholderMark, tv_usec: 0), timeval(tv_sec: time(nil), tv_usec: 0)]
        futimes(placeholderFD, &markTimes)
        var placeholder = stat()
        let statFailure = fstat(placeholderFD, &placeholder) == 0 ? 0 : errno
        close(placeholderFD)
        // Without its identity we can't prove the name is still ours, so nothing more is touched.
        guard statFailure == 0 else { return statFailure }

        // Only replace the name while it is still our own empty placeholder.
        switch ownership(of: placeholder, at: toDir, to) {
        case .ours: break
        case .someoneElses: return EEXIST
        case .unknown(let code): return code
        }
        if renameat(fromDir, from, toDir, to) == 0 { return 0 }
        let renameFailure = errno
        if case .ours = ownership(of: placeholder, at: toDir, to) { unlinkat(toDir, to, 0) }
        return renameFailure
    }

    private enum Ownership {
        case ours
        case someoneElses
        /// The name couldn't be examined (for example the drive dropped): not a collision.
        case unknown(Int32)
    }

    /// Whether the name still holds the empty file we created, or something put there since.
    private static func ownership(of placeholder: stat, at dir: Int32, _ name: String) -> Ownership {
        var current = stat()
        guard fstatat(dir, name, &current, AT_SYMLINK_NOFOLLOW) == 0 else {
            let code = errno
            return code == ENOENT ? .someoneElses : .unknown(code)
        }
        let isSameEmptyFile = current.st_dev == placeholder.st_dev && current.st_ino == placeholder.st_ino
            && current.st_size == 0
        return isSameEmptyFile ? .ours : .someoneElses
    }

    // MARK: Leftover placeholders

    /// Access time stamped on a placeholder (15 June 1980, noon UTC), so one left behind by a crash
    /// or an unplugged drive can be told apart from a real empty file. The access time carries the
    /// mark because the modification time has to stay truthful: it is how old the placeholder is.
    private static let placeholderMark = 329_918_400
    /// FAT stores local time, so allow a day either side when reading the mark back.
    private static let markTolerance = 86_400
    /// A placeholder normally lives for an instant. Older than this, the move that made it is gone.
    private static let leftoverAge: TimeInterval = 60
    /// One removal at a time, so two copies can't both decide the same leftover is theirs to delete.
    private static let removalLock = NSLock()

    /// True when the name holds an empty, marked placeholder: an interrupted move, not real content.
    static func isPlaceholder(dir: Int32, _ name: String) -> Bool {
        var current = stat()
        guard fstatat(dir, name, &current, AT_SYMLINK_NOFOLLOW) == 0 else { return false }
        return isMarkedPlaceholder(current)
    }

    /// Deletes a placeholder an interrupted move left at this name, so the name is free again.
    /// Only ever removes an empty marked file that is too old to belong to a move in progress.
    static func removeLeftoverPlaceholder(dir: Int32, _ name: String, now: Date = Date()) {
        removalLock.lock()
        defer { removalLock.unlock() }
        var current = stat()
        guard fstatat(dir, name, &current, AT_SYMLINK_NOFOLLOW) == 0, isMarkedPlaceholder(current) else { return }
        let claimed = Date(timeIntervalSince1970: TimeInterval(current.st_mtimespec.tv_sec))
        guard now.timeIntervalSince(claimed) >= leftoverAge else { return }
        unlinkat(dir, name, 0)
    }

    private static func isMarkedPlaceholder(_ file: stat) -> Bool {
        let isRegularFile = (file.st_mode & S_IFMT) == S_IFREG
        let isMarked = abs(file.st_atimespec.tv_sec - placeholderMark) <= markTolerance
        return isRegularFile && file.st_size == 0 && isMarked
    }
}
