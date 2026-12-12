# Orbit user guide

[Back to Orbit](../README.md)

A read-only disk explorer for macOS 26 or later. Built with SwiftUI, AppKit and Darwin. No third-party dependencies.

## Install locally

Use the macOS 26 SDK and Swift 6.2 or later from Xcode or Command Line Tools. From the project directory, run `tools/test.sh` if you want to run the tests. To install Orbit, run

```sh
tools/package.sh
tools/install.sh
```

The installer copies the locally signed app to `~/Applications/Orbit.app` and its launcher to `~/.local/bin/orbit`. It stops if either already exists. To update the app, run `tools/package.sh` followed by `tools/update.sh` on the same filesystem. Quit and reopen Orbit to use the new version. The previous app remains in the reported build directory until you clear it. To uninstall, move those two items to the Trash. The script leaves shell settings alone. Add `~/.local/bin` to your PATH if needed.

Open Orbit in Spotlight, run `orbit` to open the app or run `orbit .` to scan a directory in a new window. Orbit opens the last saved startup drive scan if available. Launching from Spotlight or running `orbit` alone never starts a directory scan. Choose a drive to start, use **Rescan** to refresh saved results, or choose **Scan Folder** (⌘O) to limit the scan. Passing a folder to the launcher starts that scan explicitly.

## Scan coverage

Select the skipped count to see why items may be missing and how to grant access. Space outside the scan can include system data, snapshots and [cloud folders](#cloud-folders). See [what gets counted](#what-gets-counted) for details.

macOS may ask for access when a scan reaches protected locations, including other apps’ containers. You can decline and browse partial results. Review individual grants in **System Settings → Privacy & Security → Files & Folders**. [Full Disk Access](https://support.apple.com/en-us/149699) is optional and broad. Reopen Orbit after changing permissions and run **File → Full Scan** to refresh the results.

The default local build uses an ad hoc signature. Updates can cause macOS to request permission again. Developers with a signing certificate can set `ORBIT_SIGN_IDENTITY` to the same code-signing identity when running `tools/package.sh` across builds. Orbit never changes privacy settings.

## Cloud folders

By default, broad scans defer each standard macOS user Library’s `CloudStorage` and `Mobile Documents` directories. Listing a synced dependency tree can block local work while macOS waits for the provider. **Cloud excluded** lists the paths left out of the totals, including any copies that occupy local space. Select a path there to scan only that folder, or choose **Rescan Including Cloud Folders** for a complete traversal subject to permissions. Either option can take substantially longer. Ordinary Rescan returns to the default scope. Direct scans inside a provider still work.

Other sync locations and similarly named project directories are scanned normally. This is a path-based optimization, so it cannot guarantee a scan will never encounter a slow provider.

## Mounted OrbStack volume

When OrbStack mounts its NFS share, select **App storage → OrbStack** to see **OrbStack usage on this Mac**. Orbit checks the allocated size of the current user’s storage automatically when you open the view. **Refresh** updates the measurement. The second figure, **Inside OrbStack**, comes from macOS’s cached mount statistics and may be stale. Don’t add the two figures together. **Show in Finder** opens the mounted folder.

The OrbStack view also asks its local Docker engine for a [disk usage report](https://docs.docker.com/reference/cli/docker/system/df/). Choose **Volumes**, **Images**, **Containers** or **Build cache** and search the size-ranked list. Volume entries show attached containers, including stopped ones. A missing attachment doesn't mean the data is safe to delete. Image layers and cache entries may overlap. Container sizes cover writable layers. The category sizes cannot be added to predict space used or reclaimable on the Mac.

Select **Explore** on a volume to scan that [mounted directory](https://docs.orbstack.dev/features/native-files) and browse its folders inside Orbit. A large volume can take time. Cancel or go back to stop the scan. Reading directory metadata can prompt for network volume access in macOS. Selecting a file reveals it in Finder. Linux machines are listed with their status when available. OrbStack’s machine list reports no measured per-machine sizes.

Orbit recognizes both `data.img.raw` and the older `data.img` layout. A drive scan can include the measured storage even if macOS permits reading the file’s metadata but restricts listing its parent folder. Orbit still flags the folder as incomplete. If the file itself is inaccessible or storage has moved, use **Open OrbStack** and check **Settings → Storage**. Orbit won’t ask you to locate the file.

## Virtual disks

Select **Virtual disks** after scanning a drive. Orbit looks for [OrbStack’s storage image](https://docs.orbstack.dev/faq), Docker Desktop, Colima and Lima disks, VM packages such as Parallels, VMware and UTM, and common formats including VDI, VHDX, VMDK, QCOW2 and sparse bundles. Search by name or provider. A package includes its contents once. Sizes already contribute to the drive scan. A separate guest mount such as `~/OrbStack` adds no extra bytes to the host total.

**On disk** shows allocated bytes. If the file length exceeds the allocation by at least 1 MB, Orbit also displays the length. This is common for sparse images. A package size includes supporting files. The view uses names and metadata, so custom image layouts, relocated storage and restricted locations can be missed. Scan the drive or folder containing the image. Orbit never boots a VM or inspects the files inside it.

**Size unknown** means Orbit couldn't measure a location. Select the row to try choosing the protected folder explicitly or see access guidance. An entry marked **≥** has a partial size. A small `.orbstack` folder can hold configuration while the disk image lives in a separate group container. If macOS blocks access, check Storage in OrbStack settings. Avoid removing VM files directly.

## During a scan

Orbit uses up to six workers to read different directories concurrently. The scan shows the largest top-level entries found so far, elapsed time and recent throughput. The wave indicates activity. The final count is unknown until enumeration finishes. The number of directories, cached metadata, access permissions, drive type and other disk activity affect scan time.

## Returning to a drive

On launch, the saved view stays unchanged until you request a scan. During a drive refresh, Orbit can show the previous result while checking for changes. The window marks this as a saved view. You can browse it, search, or stop the refresh. **Rescan** (⌘R) uses the same process. macOS can report drive capacity independently of the scan.

Orbit records a per-volume FSEvents marker before it starts scanning. On the next pass it checks the journal and rereads the changed paths and their ancestors. Unchanged directories are reused only when their filesystem identifiers still match. Paths containing hard links or read failures are checked again. A missing or unreliable journal, a new volume identity or a baseline older than 24 hours triggers a full traversal. FSEvents delivery is asynchronous, and a scan is not an atomic snapshot. After changing permissions or for a fresh check, use **File → Full Scan** (⇧⌘R). Both modes defer cloud folders by default.

**Changes** compares the two most recent comparable local drive results. It sorts the current level by absolute size change. Select a folder to follow growth to its source. Removed items are historical and cannot be opened. A rename can appear as a removal and an addition. Grouped entries or changes in permissions can affect comparisons. The previous result used in the comparison is kept in memory for this session.

## Explore

- The inner ring shows the immediate contents of the current location. Moving outward adds up to three more levels. Hover for a path and size. Select a sector or row to go deeper. Use the back arrow (⌘[) or breadcrumbs to go up.
- **Large files** ranks individual files throughout the current subtree. **AI & dev** looks for commonly used directory names, including hidden agent state, model stores, package caches, worktrees and build outputs. Name matches are clues. They do not establish which process wrote files or whether they are safe to delete.
- Search (⌘F) filters by name. Recursive lists show up to 250 matches. The Virtual disks view lists unmeasured locations first, then measured results by size. Matching parent folders include their descendants, so a matching subtree appears once. Small entries may be grouped. Scan a specific folder to restore its immediate detail.
- Right-click a row to copy a path or reveal the item in Finder. Orbit never removes files. Use ⌘R to refresh after changes.

## What gets counted

The scanner reads directory metadata with `getattrlistbulk`, sums allocated bytes for regular files and counts hard-linked data once per scan. It skips symbolic links, nested mounts and firmlinks. Unreadable entries, changes during enumeration and depth beyond 128 can make results incomplete. Small slices may be invisible at chart resolution. APFS snapshots, shared clone blocks, other volumes sharing a container, filesystem metadata and protected files mean totals can differ from used disk space. Allocated size cannot predict how much space deleting a file would free.

To limit memory, the scan retains all immediate root entries, then at least the largest 16 children and every entry of 1 MB or more per nested folder. After 100,000 entries it also summarizes folders below the third level that total under 1 MB. The scan keeps paths to unreadable directories and files with significant gaps between length and allocated size visible. Totals still include grouped entries.

## Privacy and development

By default, Orbit saves one result per identified drive in `~/Library/Caches/app.orbit.diskexplorer.snapshots`. Snapshots contain names, metadata, excluded paths, sizes and journal markers. They are local, unencrypted cache files with user-only permissions (0700 directory, 0600 files), limited to 96 MiB per result and 192 MiB total. macOS can purge them. Use **Manage saved scans** in the sidebar to clear them or turn saving off. Disabling persistence clears the saved copies. Open results stay in memory. Individual folder scans and scans including cloud folders are never saved.

Orbit reads directory metadata without opening scanned files. There is no analytics service. Opening the mounted OrbStack view uses the system curl executable to request only the disk usage report over OrbStack’s local Unix socket. Orbit ignores the active Docker context, proxies and curl configuration. It also runs the bundled OrbStack CLI’s machine list command when available. Neither the report nor the individual volume scans are saved by Orbit. Finder and the clipboard receive paths or names only when requested. macOS controls permission records and standard file dialog history.

For a synthetic interface demo, run `tools/package.sh debug` followed by `open -n .build/debug/Orbit.app --args --demo`. Add `--scanning` after `--demo` to simulate a scan in progress. The sample tree is excluded from release builds. Keep real scans, screenshots, app bundles and build directories out of the repository. The local build uses ad hoc signing. Public binary releases would require a separate signing and notarization workflow.
