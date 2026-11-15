# System Architecture & Technical Design

The architectural blueprint, module boundaries, data flows and design principles for **Auto**.

See also: [CLAUDE.md](CLAUDE.md), [ROADMAP.md](ROADMAP.md).

> **Status:** `App/`, `UI/` and `Core/` exist (Phase 2 ingest parity, in progress). `Integrations/` has the thumbnail adapter; Resolve and transcoding, and the Phase 3 pipeline, are still the target design (see ROADMAP.md). Keep this file in sync as modules land.

---

## 1. High-Level System Architecture

Auto is a single-process macOS menu bar app (`LSUIElement`, no Dock icon). It cleanly separates the SwiftUI interface, shared app state, pure processing engines, and adapters to external tools.

```mermaid
flowchart TD
    subgraph UILayer ["UI (Auto/UI)"]
        Main["MainView\nsidebar + content panel"]
        Sidebar["Sidebar\ntabs, New Shoot, account"]
        Media["MediaView\ncards, Shoots grid (ShootTile), drives"]
        CardRow["CardRow\nper-card phase, Add to Shoot, actions"]
        NewShoot["NewShootView\nsheet: create shoot"]
        AddFootage["AddFootageSheet\ncopy a card into a shoot, duplicates, notices"]
        SyncPopover["ShootSyncPopover\nCheck Again, Verify Contents, Sync Now, Stop"]
        Settings["SettingsView"]
    end

    subgraph AppLayer ["App (Auto/App)"]
        Delegate["AppDelegate\nNSStatusItem, main window"]
        Entry["AutoApp\n@main, placeholder Settings scene"]
        Model["AppModel\n@Observable state + orchestration"]
        CardModel["Card\none connected card"]
        SyncState["ShootSyncState / SyncBadge\nper-shoot sync state, SyncMetaStore"]
    end

    subgraph CoreLayer ["Core engines (Auto/Core)"]
        Watcher["VolumeWatcher\nmount / unmount"]
        Classifier["VolumeClassifier\ncards vs drives"]
        Scanner["CardScanner\nmedia + camera detection"]
        Index["DriveIndex\nwork folder, name+size keys"]
        Verifier["BackupVerifier\nhash-compares card files"]
        Copy["CopyEngine\nverified copy"]
        Planner["ShootPlanner\nfolder layout, copy jobs, status"]
        ShootFs["ShootFolders\ncreate / adopt, sidecar write"]
        Registry["ShootRegistry / ShootStore\nknown shoots, availability"]
        Coverage["ShootCoverageChecker\nchecksum coverage inside a shoot"]
        Membership["ShootMembership\nper-shoot verified copies for the card browser"]
        Dupes["IngestDuplicates\ncard files already verified elsewhere"]
        Hasher["FileHasher\ncancellable MD5, uncached reads"]
        Cache["ChecksumStore\npersistent MD5 cache"]
        SyncCheck["ShootSyncChecker\nsize pass, then checksum pass, read-only"]
        SyncPlan["ShootSyncPlanner\nSync Now plan: copy missing, never delete"]
    end

    subgraph Integrations ["Integrations (Auto/Integrations)"]
        Thumbs["ThumbnailProvider\nQuickLook adapter"]
        Resolve["ResolveClient\nDaVinci Resolve scripting (planned)"]
        Transcode["Transcoder\nAVFoundation / ffmpeg (planned)"]
    end

    subgraph External ["Outside the app"]
        Cards[("Camera cards\n/Volumes/*")]
        Work[("Work folder\nShoot/Video|Photo/Camera/...")]
        ShootReg[("~/Library/Application Support/Auto/shoots.json\nshoots, mirrors, pendingSync")]
        ChecksumFile[("~/Library/Application Support/Auto/checksums.json")]
        SyncMetaFile[("~/Library/Application Support/Auto/sync-meta.json")]
        DR["DaVinci Resolve"]
    end

    Entry --> Delegate
    Delegate --> Model
    Delegate --> Main
    Delegate --> Settings
    Main --> CardRow
    CardRow --> AddFootage
    CardRow --> NewShoot
    Main --> Model
    CardRow --> Model
    NewShoot --> Model
    Settings --> Model
    Model --> CardModel
    Model --> Watcher
    Watcher --> Classifier
    Model --> Scanner
    Model --> Index
    Model --> Verifier
    Model --> Copy
    Model --> Planner
    Model --> ShootFs
    Model --> Registry
    Model --> Coverage
    Model --> Membership
    Model --> Dupes
    Model --> Hasher
    Model --> Cache
    Model --> SyncCheck
    Model --> SyncPlan
    Model --> SyncState
    Model --> Thumbs
    Media --> SyncPopover
    Watcher -.-> Cards
    Scanner --> Cards
    Verifier --> Cards
    Copy --> Cards
    Index --> Work
    Verifier --> Work
    Copy --> Work
    ShootFs --> Work
    Coverage --> Work
    Membership --> Work
    Registry --> ShootReg
    Hasher --> Work
    SyncCheck --> Work
    SyncPlan --> Work
    Cache --> ChecksumFile
    SyncState --> SyncMetaFile
    Model -.-> Transcode
    Model -.-> Resolve
    Transcode -.-> Work
    Resolve -.-> DR

    classDef planned stroke-dasharray: 5 5
    class Transcode,Resolve planned
```

---

## 2. Directory Layout & Module Responsibilities

```text
Auto/                         # repo root
├── Auto.xcodeproj/           # Xcode project (file-system synchronized groups)
│   └── xcshareddata/xcschemes/Auto.xcscheme   # shared scheme: Auto + AutoTests
├── Auto/                     # App target sources
│   ├── App/                  # Entry point + shared state (thin)
│   │   ├── AutoApp.swift     #   @main; placeholder Settings scene (Cmd-comma goes to AppDelegate)
│   │   ├── AppDelegate.swift #   NSStatusItem (left click: window, right click: menu); main window (Settings is a tab)
│   │   ├── AppTab.swift      #   sidebar tabs + light/dark AppearanceMode
│   │   ├── Format.swift      #   shared count and byte-size wording
│   │   ├── AppModel.swift    #   @Observable state and init only; orchestration lives in the AppModel+*.swift extensions
│   │   ├── AppModel+AddFootage.swift #   add footage: coverage checks for a card against a shoot
│   │   ├── AppModel+Browser.swift #   card browser: file groups, thumbnail cache, read-only file actions
│   │   ├── AppModel+BrowserMembership.swift #   card browser membership: which shoots hold the card's verified copies
│   │   ├── AppModel+Copy.swift #   card copies: destination planning, CopyEngine runs, copy queue, errors
│   │   ├── AppModel+Cull.swift #   photo cull: start, stop, undo, and the app-wide apply lock
│   │   ├── AppModel+Shoots.swift #   shoot registry: load, discover, create, adopt, manage copies
│   │   ├── AppModel+Sync.swift #   mirror checks and Sync Now on one serial app-wide worker
│   │   ├── AppModel+Volumes.swift #   volume mount handling: card and drive changes, startup loads
│   │   ├── AppModel+Import.swift #   manual import scheduling: fan-out to every online copy, pendingSync, queued with card ingests, cull lock
│   │   ├── AppModel+AddFiles.swift #   Add Files sheet and Finder drop entry points
│   │   ├── AppModel+VideoEdit.swift #  Video Edit readiness: MCP registration, Resolve running
│   │   ├── ImportJob.swift   #   manual import job (its own job, not a pseudo-card)
│   │   ├── ImportStaging.swift #   staged import (sources, duplicates) before commitImport
│   │   ├── ShootItem.swift   #   ShootItem (registry record + availability, summary, thumbnail); ShootSheetRequest
│   │   ├── ShootCoverageState.swift # CoverageKey (shoot, card) and CoverageState per pair
│   │   ├── ShootSyncState.swift # ShootSyncState (per-shoot check/sync state), SyncBadge (green/yellow/grey), SyncMetaStore (sync-meta.json)
│   │   ├── CullCoordinator.swift #   per-shoot cull runs, waiting on ingest/sync, app-wide cull lock
│   │   └── Card.swift        #   one connected card: volume, files, cameras, phase, copy plan
│   ├── UI/                   # SwiftUI views only, no I/O
│   │   ├── MainView.swift    #   sidebar + floating content panel, switches on AppModel.selectedTab
│   │   ├── Sidebar.swift     #   logo, tabs, New Shoot button, account row (appearance menu)
│   │   ├── MediaView.swift   #   Media tab: stats, cards, Shoots grid, drives
│   │   ├── ShootTile.swift   #   one shoot in the grid: thumbnail, counts, offline/missing state, sync badge, Copies menu, actions
│   │   ├── ShootSyncPopover.swift #   per-shoot sync popover: copies, last check, Check Again (⌥ deep), Verify Contents, Sync Now, Stop
│   │   ├── VideoEditView.swift # Video Edit tab: shoot list, readiness checklist, sync/junk options, Claude model (Build button disabled until the engine lands)
│   │   ├── PhotoEditView.swift #   Photo Edit tab: photo cull, bottom progress bar, result banners, live rejects grid (CullLiveRejectsGrid)
│   │   ├── CullSettingsSheet.swift #   cull settings: criteria, mode cards, model, Advanced (budget, per-mode prompt)
│   │   ├── Theme.swift       #   adaptive color tokens, SurfaceCard, PrimaryPillButtonStyle
│   │   ├── BrowserChrome.swift #   pieces shared by the card and shoot browsers
│   │   ├── CardRow.swift     #   per-card header, phase content and actions, Add to Shoot menu, per-camera day chips; static StatusDot
│   │   ├── CardBrowserView.swift # read-only Finder-style card browser (icons/list, locations sidebar); opened by clicking a card
│   │   ├── CardBrowserView+AddToShoot.swift #   file menu and Add to Shoot flow with duplicate check
│   │   ├── CardBrowserView+Files.swift #   icon grid and list table for the card browser
│   │   ├── CardBrowserPieces.swift #   small views the card browser is built from
│   │   ├── ImportProgressRow.swift # one import job's progress row
│   │   ├── CopyProgress+Display.swift # progress wording shared by copy and import rows
│   │   ├── DayChip.swift     #   recording-day chip, shared by CardRow and the New Shoot sheet
│   │   ├── ShootBrowserView.swift #   shoot browser: grid/list, breadcrumb, Quick Look, Finder drops
│   │   ├── ShootBrowserView+Dropping.swift #   Finder drops onto the shoot browser, copies only
│   │   ├── ShootBrowserView+Files.swift #   icon grid and list table for the shoot browser
│   │   ├── ShootBrowserPieces.swift #   small views the shoot browser is built from
│   │   ├── ShootItem+Display.swift #   availability checks and menu labels for shoot items
│   │   ├── NewShootView.swift#   sheet: create mode (name, date, location) or add-footage mode
│   │   ├── AddFootageSheet.swift #   add a card's footage to a shoot: card picker, completeness banner, Add N files
│   │   ├── AddFilesSheet.swift #   add files or folders to a shoot: camera sort, duplicates, staging
│   │   └── SettingsView.swift#   Settings tab; "Soon" rows persist values nothing reads yet
│   ├── Core/                 # pure, testable engines, no SwiftUI
│   │   ├── VolumeWatcher.swift     #   NSWorkspace mount notifications, refresh off main
│   │   ├── VolumeClassifier.swift  #   card vs work/backup drive vs ignored volume
│   │   ├── VolumeSpace.swift       #   free bytes on a volume (exFAT/FAT report 0 for "important usage")
│   │   ├── VolumeIdentity.swift    #   card / volume identity (volume UUID + normalized path)
│   │   ├── MediaTypes.swift        #   extensions → MediaKind, skipped folders
│   │   ├── MediaFile.swift         #   MediaFile, MediaKind, Camera models
│   │   ├── CardScanner.swift       #   enumerate media, camera detection, shoot date
│   │   ├── DriveIndex.swift        #   work-folder media grouped by name+size
│   │   ├── BackupVerifier.swift    #   checksum-compares card files with drive candidates
│   │   ├── CopyEngine.swift        #   verified copy with cancel, collision skip, expected-checksum guard, copy-root containment
│   │   ├── ShootDays.swift         #   recording days per camera (ShootDays.byCamera)
│   │   ├── ShootSelection.swift    #   (camera, day) include-set for a shoot; unselected files stay on the card
│   │   ├── ShootPlanner.swift      #   shoot folder naming, planned folder rows, copy jobs, destination checks (checkDestination/createDirectories)
│   │   ├── ShootPlanner+FlatNames.swift #   flat-layout file naming: stem sets and collision-free names
│   │   ├── CardPhase.swift         #   card phase after scan and verification, plus cross-card status
│   │   ├── Shoot.swift             #   Shoot model (id, name, day, folder)
│   │   ├── ShootSidecar.swift      #   `.auto-shoot.json` codec, versioned (v1)
│   │   ├── ShootFolders.swift      #   classify names/folders, create shoots (exclusive mkdir, sidecar write), adopt
│   │   ├── ShootRegistry.swift     #   registry records (path, mirrors, pendingSync), merge rules, per-copy resolution, discovery
│   │   ├── ShootStore.swift        #   load/save of the shoot registry, plus availability types
│   │   ├── CorruptFileQuarantine.swift #   sets aside unreadable Auto-written files by renaming, never deleting
│   │   ├── ShootCoverage.swift     #   checksum coverage of a card's day inside a shoot folder (cancellable, off main)
│   │   ├── ShootMembership.swift   #   per-shoot verified copies for the card browser (sequential, read-only, excludes nested shoots, never reports partial results)
│   │   ├── CardBrowser.swift #   groups card files: Not Backed Up / one group per shoot holding a verified copy / Backed Up Elsewhere
│   │   ├── ShootBrowser.swift      #   shoot browser core (see docs/plans/shoot-files.md)
│   │   ├── ImportPlanner.swift     #   manual import copy plan, reusing ShootPlanner
│   │   ├── ImportScanner.swift     #   expands sources, detects camera, refuses in-shoot and reserved sources
│   │   ├── ImportDuplicates.swift  #   import duplicates by checksum, anywhere in the primary copy (incl. _Rejects)
│   │   ├── GridSelection.swift     #   Finder-style selection and arrow/Home/End navigation over sectioned grids (pure model, no AppKit)
│   │   ├── ShootSummary.swift      #   shoot counts + representative file
│   │   ├── IngestDuplicates.swift  #   card files already verified elsewhere (name + size + MD5), by place; nothing hashes here
│   │   ├── FileHasher.swift        #   cancellable MD5 of a file (8 MB chunks, F_NOCACHE)
│   │   ├── ExclusiveRename.swift   #   move to a name only if free: RENAME_EXCL, or a claimed placeholder on exFAT/FAT
│   │   ├── ChecksumStore.swift     #   persistent MD5 cache (checksums.json), keyed by volume, path, size, mtime, inode, ctime; serialized saves
│   │   ├── ShootSync.swift         #   ShootSyncChecker: inventories copies, size pass then checksum pass; read-only, fails closed
│   │   └── ShootSyncPlan.swift     #   ShootSyncPlanner: Sync Now plan (copy missing files from a good copy); never deletes or overwrites
│   │   ├── MainThreadProbe.swift   #   records whether instrumented engines ran on main (tests assert it)
│   │   └── Cull/                   #   photo cull engines (pure Swift)
│   │       ├── CullModels.swift    #   PhotoRecord, PhotoMetrics, FaceInfo, FileStamp
│   │       ├── CullError.swift     #   cull error cases with user-facing messages
│   │       ├── CullJournalEvent.swift #   journal event codec for cull runs, moves and undo
│   │       ├── CullSettings.swift  #   CullModel and CullSettings: model alias and run options
│   │       ├── CullCriterion.swift #   cull criteria: exposure, duplicates, unusable, horizon, cropped, eyes
│   │       ├── PhotoCatalog.swift  #   photos on the primary copy's Photo/<cam> folders
│   │       ├── PhotoGrouper.swift  #   burst grouping by capture time + dHash
│   │       ├── LocalTriage.swift   #   local pre-pass (blur, clipping, eyes closed) before Claude
│   │       ├── CullMode.swift      #   Gentle/Balanced/Selective/Strict/Selects and their thresholds
│   │       ├── CullModePrompts.swift # per-mode stance text + great-photo guide and score rubric
│   │       ├── CullPromptBuilder.swift # mode-neutral workspace CLAUDE.md, per-mode run section and schema, final-round prompts
│   │       ├── SelectsRound.swift  #   Selects final round planning: pool, snake batches, exact quotas, merge
│   │       ├── CullLiveReject.swift #  streamed reject + short tag label for the live grid
│   │       ├── CullEstimator.swift #   cull cost estimate
│   │       ├── CullGrades.swift    #   FrameRole, CullGrades (weighted quality, score), ModelGrades
│   │       ├── CullPolicy.swift    #   grades -> one decision per photo, per mode
│   │       ├── CullJournal.swift   #   write-ahead journal in <shoot>/.auto-cull/ for undo
│   │       ├── CullApplier.swift   #   moves rejects (dir-fd renames, RENAME_EXCL, rollback, undo)
│   │       ├── CullApplier+Apply.swift #   apply: move rejects via dir-fd renames with rollback
│   │       ├── CullApplier+Undo.swift #   undo: restore a run's moves, newest first, on each copy
│   │       ├── LiveCullApplier.swift #   live file-system implementation of the applier
│   │       ├── CullReplay.swift    #   replays completed cull runs onto other copies
│   │       ├── CullRunner.swift    #   one run: analyze, group, triage, Claude per group, policy, apply
│   │       ├── CullRunner+Apply.swift #   last step: move rejects, or restore them on stop or failure
│   │       ├── CullRunner+FinalRound.swift #   Selects final round: elimination rounds over the best keeps
│   │       └── CullRunner+FirstPass.swift #   first pass: local triage, then Claude grades each group
│   │   └── VideoEdit/              #   video edit (sync + Resolve) engines
│   │       ├── VideoEditSettings.swift # options + defaults store
│   │       ├── VideoEditReadiness.swift # pre-run checklist (footage, main copy, MCP, Resolve open)
│   │       ├── VideoCatalog.swift  #   AudioSyncSource list: clips + recorder audio under Video/<camera>
│   │       ├── AudioEnvelope.swift #   EnvelopeBuilder: mono 8 kHz -> 100 Hz log-loudness onset curve (gain-independent)
│   │       ├── AudioSyncMatcher.swift # FFT cross-correlation: offset, correlation, peak ratio
│   │       ├── AudioSyncPlanner.swift # events per recording, merges recorders, flags weak matches, assigns tracks
│   │       └── AudioSyncAnalyzer.swift # catalog -> read -> match -> plan (read-only)
│   ├── Integrations/         # adapters behind protocols; faked in tests
│   │   ├── ThumbnailProvider.swift #   protocol: preview image for a media file
│   │   ├── QLThumbnailProvider.swift # QuickLookThumbnailing adapter
│   │   ├── QuickLookPreviewer.swift # shared Quick Look panel; takes control via the responder chain (AppDelegate forwards)
│   │   ├── ClaudeRunner.swift      #   Claude run interface (cull; video edit adds an MCP config + tool allowlist)
│   │   ├── ResolveMCP.swift        #   reuses the user's `davinci-resolve` MCP entry from ~/.claude.json for headless runs
│   │   ├── ClipAudioReader.swift   #   ClipAudioReading + AVClipAudioReader (AVAssetReader audio mix -> envelope)
│   │   ├── ClaudeCLIRunner.swift   #   `claude -p` adapter (posix_spawn in its own process group, cancel/timeout)
│   │   ├── CullWorkspace.swift     #   app-managed workspace for `claude -p` (own CLAUDE.md, Read-only settings)
│   │   ├── PhotoAnalyzer.swift     #   photo analysis interface (local metrics + previews)
│   │   ├── ImageIOPhotoAnalyzer.swift # ImageIO metrics, face boxes and previews for the cull
│   │   └── (planned, Phase 3) Resolve / transcoder adapters
│   └── Assets.xcassets
├── AutoTests/                # Swift Testing target (hosted in Auto.app)
│   ├── Support/FixtureCard.swift   #   builds a fake card in a temp dir
│   └── *Tests.swift          #   one file per Core engine, plus AppModelTests
├── .claude/agents/           # Routed subagents: scout (haiku), architect (opus),
│                             #   implementer (sonnet), reviewer (opus), docs-keeper (haiku)
├── .claude/skills/           # Claude Code skills
│   ├── engine-builder/       #   how to add a Core engine / pipeline step
│   ├── rapid-sprint/         #   scope + pacing against ROADMAP.md
│   └── release-readiness/    #   pre-release verification checklist
├── ARCHITECTURE.md           # this file
├── CLAUDE.md                 # Claude Code instructions
├── ROADMAP.md                # phases, status, backlog, decisions
└── README.md
```

| Layer | May depend on | Must not |
| :--- | :--- | :--- |
| `UI` | `App` (via `@Environment(AppModel.self)`) | Touch files, volumes, processes |
| `App` | `Core`, `Integrations` | Contain copy or pipeline logic itself |
| `Core` | Foundation, CryptoKit, ImageIO, AVFoundation; AppKit/DiskArbitration in `VolumeWatcher` only | Import SwiftUI or reference `AppModel` |
| `Integrations` | Foundation, `Process` / `posix_spawn`, QuickLookThumbnailing, ImageIO, Vision | Be called directly from views |

---

## 3. Data & Interaction Flow

```mermaid
sequenceDiagram
    autonumber
    actor User
    participant Watcher as VolumeWatcher
    participant Model as AppModel
    participant Scanner as CardScanner
    participant Index as DriveIndex
    participant Verify as BackupVerifier
    participant UI as MainView / CardRow / sheets
    participant Folders as ShootFolders
    participant Coverage as ShootCoverageChecker
    participant Copy as CopyEngine

    Watcher->>Model: Card mounted (/Volumes/X)
    Model->>Scanner: scan(volume)
    Scanner-->>Model: media files, cameras, shoot date
    Model->>Index: build(work folder), when the work drive is ready
    Index-->>Model: candidates keyed by name+size
    Model->>Verify: triage files, hash candidates (cached by drive mtime)
    Verify-->>Model: matched / missing per file
    alt every file matched by hash
        Model->>UI: Status = backed (green)
    else files missing
        Model->>UI: Status = unbacked, offer Add to Shoot or New Shoot
        alt New Shoot (name, date, location)
            User->>UI: Enter name, pick date and location
            UI->>Model: createShoot(name, date, parent)
            Model->>Folders: create: exclusive mkdir (parent must exist), sidecar O_EXCL temp, RENAME_EXCL
            Folders-->>Model: Shoot (sidecar written)
            Model->>Model: save registry (serialized)
        else Add to Shoot (existing shoot, same or other card)
            User->>UI: Pick shoot, check files in the shoot's date
            UI->>Model: addFootage(shoot, card, selection)
            Model->>Coverage: fresh coverage (checksum, only inside the shoot folder)
            Coverage-->>Model: copies per card file
            Model->>Model: re-read sidecar, plan only files not in the shoot
            Model->>Model: create Video/Photo/<camera> inside the shoot
            Model->>Copy: run(jobs), each destination re-checked
            loop each file
                Copy->>Copy: stream to unique O_EXCL partial, hash while reading
                Copy->>Copy: F_FULLFSYNC, re-read uncached, compare hashes
                Copy->>Copy: renamex_np RENAME_EXCL to final name
                Copy-->>Model: progress
            end
            Copy-->>Model: outcome (copied keys, failures)
            Model->>Coverage: re-check coverage for the shoot and card
        end
        Model->>Verify: re-verify card files (verified copies in any online shoot count)
        Model->>UI: Status = backed, or Not backed up (unselected files remain missing)
    end
```

Card browser membership is a separate, read-only pass. While the browsed card is on screen and the main window is visible, `AppModel` runs `ShootMembership` once per online shoot (sequentially, off main, excluding nested shoots) and stores the verified copies in `browserMembership`. Scan, copy and recompute cancel and invalidate it, and a generation guard drops stale results. It never feeds the backed-up status or Add Footage coverage, and a partial or cancelled shoot is never reported.

### Ingest fan-out

A shoot can have mirror copies on other drives (`ShootRecord.mirrors`, added explicitly and never on the same drive). When footage is added, `ShootPlanner` builds one copy job per file per online copy, each with its own `CopyEngine` root. A copy that is offline, failed or left out of the run is recorded in `pendingSync`, and the tile and card show it. A card counts as backed up once a file is verified on at least one copy. Overlapping copies into a shoot queue (`queuedBehind`) instead of failing, and ingest and Sync Now never run at the same time.

### Sync check

`ShootSyncChecker` inventories each online copy, read-only. It skips hidden and partial files and nested shoots, and records unreadable entries rather than dropping them.

1. **Size pass:** compares paths and sizes. It fires `onSizePass` at once, so the tile can show a partial result before any hashing.
2. **Checksum pass:** MD5s each file present on two or more copies. `ChecksumStore` answers first. A file whose volume, path, size, mtime, inode and ctime match a cached entry is not re-read. A deep check (Verify Contents, or ⌥ Check Again) ignores the cache and re-reads every byte.

Any uncertainty is a conflict or "not checked", never "in sync". A clean checksum check clears `pendingSync` for copies that were pending when it began. A cached green is "unchanged since last read", not proof against bit rot.

### Sync Now

Sync Now acts only on a complete `.checksums` report with nothing "not checked". `ShootSyncPlanner` creates one job per file missing from a copy, sourced from a verified copy, with `onCollision: .skip` and `expectedChecksum` set. The jobs run through `CopyEngine` (stream, `F_FULLFSYNC`, uncached re-read, `RENAME_EXCL`). Nothing is deleted or overwritten. A file that differs at the destination is a conflict and is left for the user. Stop keeps finished copies and drops queued work.

### Duplicate detection

`BackupVerifier` already decides which card files have a checksum-identical copy somewhere, by name and size, then MD5. `IngestDuplicates` groups those verified files by where the copy lives (a shoot, or a plain folder on a drive) for the Add Footage block. Duplicates are left out of the plan by default. "Copy duplicates anyway" includes them. The card browser asks before copying duplicates ("Copy Anyway"). Renamed files are not detected.

### Manual import

Manual import adds footage that is not on a card, from the Add Files sheet or a Finder drop on the shoot browser. It is its own `ImportJob`, not a pseudo-card, and it reuses `ShootPlanner`, `CopyEngine`, `ShootCoverageChecker` and the ingest scheduling hooks.

1. **Sources:** the picker or a drop supplies files and folders.
2. **Scan:** `ImportScanner` expands folders, detects the camera, and refuses sources inside the shoot or in reserved folders.
3. **Duplicates:** `ImportDuplicates` matches by checksum anywhere in the primary copy, including `_Rejects`.
4. **Staging:** the staging sheet shows the plan. Nothing is copied yet.
5. **Commit:** `commitImport` queues the job with card ingests, sharing their scheduling and the app-wide cull lock.
6. **Preflight:** re-checks duplicates and changed files, and checks each destination per copy.
7. **Copy:** `CopyEngine` writes to every online copy.
8. **Offline copies:** a copy that is offline or missed a write is marked `pendingSync`.
9. **Verify:** coverage and the sync check re-run for the shoot.

Details: [docs/plans/shoot-files.md](docs/plans/shoot-files.md).

### Photo cull

Photo cull runs per shoot. It needs the primary copy online and reads `Photo/**` from it (`_Rejects`, hidden files and symlinks are skipped).

1. **Catalog:** `PhotoCatalog` lists the photos on the primary copy.
2. **Analyze:** `ImageIOPhotoAnalyzer` makes local metrics and ~1024px previews with face strips. Nothing is moved until analysis finishes.
3. **Group:** `PhotoGrouper` groups bursts by capture time and dHash.
4. **Triage:** `LocalTriage` settles the obvious cases locally.
5. **Claude grades, per group:** `ClaudeCLIRunner` runs `claude -p` in the isolated `CullWorkspace` with that group's previews. The model only describes each frame: a role (milestone, group, celebration, establishing, candid, detail, crew, accidental), a moment label, and technical / composition / subject / story grades 1-5 (`CullGrades`). The prompt is the same in every mode. Each group waits while an ingest or sync runs.
6. **Decide:** `CullPolicy` turns grades into verdicts, most certain first: triage, unusable, crew, one frame per moment, then the mode's quality floor for unprotected roles (candid, establishing). Mode knobs live on `CullMode`. Selects then runs its final round toward a soft ~15% target (`SelectsPlanner.targetCount`).
7. **Apply:** under the app-wide lock, rejects move to `Photo/<cam>/_Rejects/` on every online copy. Each move is journaled write-ahead in `<shoot>/.auto-cull/`. Stop during apply rolls the run back.
8. **Offline copies:** a copy that is offline is marked `pendingSync`. Sync Now replays completed cull runs from the primary copy onto it before copying missing files, so rejects never come back.

Every run also writes `<shoot>/.auto-cull/analysis/<date>_<runID>.json` (`CullAnalysisLog`): all decisions with grades, and per-call tokens, cost and duration. It is diagnostic only and never drives undo or sync.

Details: [docs/plans/photo-cull.md](docs/plans/photo-cull.md).

The Phase 3 pipeline (organize → proxies → Resolve project) is not built yet and is not in these diagrams.

---

## 4. Technology Stack

| Concern | Choice | Rationale |
| :--- | :--- | :--- |
| UI | SwiftUI windows hosted by an AppKit `AppDelegate` with an `NSStatusItem` | The status item opens a real window instead of a dropdown. `MenuBarExtra` was dropped; SwiftUI's `openSettings` is unreliable from an accessory-app menu, so AppDelegate routes Cmd-comma to the Settings tab of the main window. |
| State | `@Observable` `AppModel`, injected with `.environment` | Modern Observation; less boilerplate than Backed's `ObservableObject`/Combine. |
| Concurrency | Swift concurrency; default `MainActor` isolation, heavy work `nonisolated` | Keeps UI correct by default while copying runs off-main. |
| Volume detection | `NSWorkspace` mount/unmount notifications; `FileManager.mountedVolumeURLs` on refresh, off the main actor | Auto-detect cards on insert; generation guard drops stale refreshes. |
| Copy verification | Streamed CryptoKit hash on write, `F_FULLFSYNC`, uncached read-back (`F_NOCACHE`) hash compare (xxHash later for speed) | Backed's proven approach, hardened: verify what is on disk before marking backed. |
| Metadata | ImageIO (EXIF), AVFoundation (QuickTime), Sony XML sidecars | Camera model / serial detection, carried over from Backed. |
| Proxies | AVFoundation export (ffmpeg optional) | No bundled dependency for the default path. |
| Resolve | DaVinci Resolve scripting API via `Process` (Python) | Same API the `davinci-resolve` MCP uses. Studio for external scripting. |
| Tests | Swift Testing | Parameterized tests, clean `#expect` diagnostics. |
| Persistence | `UserDefaults` for settings (work folder, auto-open, appearance); the drive index is rebuilt by scanning the work folder; known shoots in `~/Library/Application Support/Auto/shoots.json`; each shoot's identity in `.auto-shoot.json` in its folder | Simple, no database. A persisted, resumable index is Phase 4. The registry is a list of known shoots; the sidecar makes a shoot findable after a relocate or rescan. |

Files in `~/Library/Application Support/Auto/`:

- `shoots.json`: known shoots, each with its primary `path`, `mirrors` and `pendingSync`. Records from before mirrors decode with none. A corrupt file is quarantined, never overwritten.
- `checksums.json`: `ChecksumStore`, MD5 cache keyed by volume, path, size, mtime, inode and ctime. Only a cache: a corrupt file means an empty cache, and it never vouches for a backup.
- `sync-meta.json`: `SyncMetaStore`, last deep-verify date per shoot, for the UI only. An unreadable file means "never verified".
- `CullWorkspace/`: working directory for `claude -p` during a photo cull (own `CLAUDE.md`, Read-only settings). Never a source of truth for any shoot.

---

## 5. Resiliency & Failure Defense

1. **Read-only sources:** Auto never writes to, renames or deletes anything on a card.
2. **Verify before trust:** A card is backed up only when every file has a checksum-identical copy on the work drive or in an online registered shoot (`BackupVerifier`). Shoot coverage (`ShootCoverageChecker`) reads only inside the shoot folder and never counts card files. Name and size only pick candidates. Copies stream into a unique `O_EXCL` partial, are flushed with `F_FULLFSYNC`, re-read uncached, and are hashed again before they count.
3. **Never overwrite:** The final name is claimed through `ExclusiveRename`, so an existing file is never replaced. On APFS/HFS+ that is `RENAME_EXCL`. exFAT and FAT drives lack it (ENOTSUP), so there the name is claimed with an empty `O_EXCL` placeholder and the file is renamed over that placeholder only. A placeholder left by a crash or unplug is marked (access time 15 June 1980) and is cleared on the next run once it is over a minute old; it never counts as a file or a sidecar. A name collision gets a unique suffix instead. An identical file from an earlier run is kept.
4. **Fixture cards (the "mock mode"):**
   - Tests build a fake card in a temp directory (DCIM / PRIVATE/M4ROOT layouts, tiny media files and sidecars) via `AutoTests/Support/FixtureCard.swift`.
   - For manual runs, launch with `-AutoFixtureCard <path>` (UserDefaults launch argument) to treat a folder as a mounted card. The window also opens at launch, since no mount event fires for it.
5. **Integration fallbacks:** *(Phase 3, planned)* If Resolve isn't running or scripting is unavailable, the Resolve step reports "skipped: Resolve unavailable" and the ingest still counts as a success. Pipeline steps are independent and re-runnable.
6. **Cancellation:** Copy and verification runs are cancellable. A failed or cancelled copy removes its partial file, so nothing half-written is left under a final name.
7. **Destination checks:** Before any folder is created and again before each copy, the destination must resolve (symlinks resolved through the nearest existing ancestor) to inside the work folder, must not be on a card, and must not have a file where a folder should be (`ShootPlanner.checkDestination` / `createDirectories`). Path containment is lexical. Dangling symlinks are rejected, and the work folder itself is never created: if it is missing (drive unplugged), New Shoot and Copy stop with an error.
8. **Shoot folders:** `ShootFolders` applies the same rules. The chosen parent must exist and is never created, each folder is made with an exclusive mkdir, and the sidecar is written with `O_EXCL` and `ExclusiveRename` through a directory fd, after a card check. An existing folder is adopted only through the explicit "Use this folder". Forgetting a shoot removes its registry entry only. A corrupt registry is kept as `shoots.json.corrupt-<ts>`, never overwritten.

---

## 6. Development & Milestone Protocol

Phases and their checklists live in [ROADMAP.md](ROADMAP.md). In summary:

- **Phase 1: Foundation.** Menu bar shell, settings, work folder, test target. *(done)*
- **Phase 2: Ingest parity with Backed.** Card detection, scanning, verified copy, shoot folders. *(engines and app wiring landed; manual end-to-end test pending)*
- **Phase 3: Editing pipeline.** Organize, proxies, Resolve project setup.
- **Phase 4: Polish & release.** Notifications, history, signing/notarization.
