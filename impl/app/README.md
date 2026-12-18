# HeaderDump.app

UIKit frontend for the existing `hdump` CLI. No header generation runs in the app.
The visual palette and card treatment follow MntKit's `Theme.swift` and `NavyUI.swift`.
Body and header source use a Dynamic Type system font, starting at 17 pt.

On a Mac with Xcode, build using the same environment as MntKit's standalone script:

```sh
SWIFTC="$(xcrun --sdk iphoneos -f swiftc)" \
CC="$(xcrun --sdk iphoneos -f clang)" \
SDK="$(xcrun --sdk iphoneos --show-sdk-path)" \
ARCHS=arm64e LDID=ldid ROOTHIDE_LIB=/path/to/libroothide \
make -C impl/app
```

Output: `impl/app/build/HeaderDump.app`. `ARCHS="arm64 arm64e"` uses `LIPO`.
The arm64e bridge and Swift importer both use `-fno-ptrauth-objc-class-ro` for iOS 15.
The app is signed with `HeaderDump.entitlements`; the installed CLI retains its own
privilege model. No shell is involved in spawning the CLI.
Both output pipes distinguish interrupted reads, EOF and other read failures.
A failed read requests cancellation and produces an error even if the child exits
with zero, so an incomplete output stream cannot become a successful UI result.
The bridge waits for the CLI's actual exited/signalled status, retrying EINTR
and ignoring an intermediate traced-stop report. The RootHide rc=202 spawn-error
cleanup reuses that wait, so a reported stop cannot make the app relinquish a
child it has not reaped. Exit values and 128+signal remain intact; no target is
automatically resumed. The existing Mac supervisor fixture compiles the exact
POSIX wait function separately from UIKit and supplies real host children, with
only an intermediate wait status controlled at the existing host boundary.
List commands subscribe to the same stdin cancellation socket as exports before
discovering or formatting results. A failed list-pipe read therefore reaches their
existing interruption checks instead of leaving that socket unobserved; cancellation
is cooperative and cannot interrupt a filesystem/runtime call already in progress.
Dump also subscribes before target discovery. Application/image/system directory
walks check the existing signal state between entries and directories, return no
partial list after a stop, and prevent cancelled resolution from continuing through
an explicit-path fallback. Sorting and a shared-cache/filesystem/Mach-O call already
in progress must finish before another check; cancellation has no fixed latency.

`jbroot("/usr/bin/hdump")` locates the tool, with `/var/jb/usr/bin/hdump` fallback.
The bridge translates host filesystem views through `/rootfs` when RootHide exposes it,
and uses `F_GETPATH` to return real paths to Filza. App and image lists decode the CLI's
JSON. `hdump list system --json` discovers system images from read-only dyld shared-cache
metadata and filesystem framework/library enumeration; the app consumes that same inventory.
Encryption decoding accepts JSON booleans and the older CLI's numeric 0/1 form.
Missing, null or malformed values (including other integers) remain unknown;
they never become a known encrypted/clear badge or a false static-mode rejection.
When the optional cache API is unavailable, the UI says so.
Nonempty catalog searches run on a cancellable serial background queue, and only
the latest query/inventory revision can update rows. Clearing search restores the
current inventory immediately; large system inventories are not compared on the UI thread.
An app-list refresh failure stays in the footer beside the previous inventory until
the next refresh, including when the callback arrives while another page is visible.
Empty failures keep their retry action; an offscreen alert is not required to see the error.
Starting an app/system refresh replaces an empty filtered result with Loading
immediately, including when the retained full inventory is nonempty. The old
No Results/Retry state cannot appear idle while its list command is running.
System-image refresh failures also retain the previous inventory and show the error
alongside its cache-availability note. Only a successful refresh replaces the rows;
an initial failure remains an empty state with Retry.
All exports, including system frameworks, invoke `hdump dump` with an argument array.
The app-detail image list shows one loading/retry row while empty; All Images is
available only after images arrive. Retrying immediately clears the old error,
shows a loading indicator and disables that row until the request finishes, so
the page does not appear idle or keep displaying a failed request during a retry.
App icons first use UIKit's optional application-icon lookup so asset-catalog-only
apps can show their native icon; unavailable APIs or lookup exceptions fall back to
bundle PNG discovery. Cached 44 pt thumbnails never change header-export behaviour.
Fallback discovery tries declared primary icons before generic filenames and retains
the exact declared filename as a candidate, including its original extension.

Every export gets a unique directory and requests `--zip`. Sharing a directory creates
a fresh Foundation coordinated `.forUploading` archive so later edits/deletions are
reflected; a sibling ZIP is never assumed to still match the directory. A ZIP row
shares that saved snapshot directly. A long imported/CLI folder name is shortened
only for its temporary share filename, leaving room for `.zip` within 255 UTF-8
bytes and preserving complete Unicode scalars; the source directory is unchanged.
Each snapshot has its own UUID directory, so these names cannot overwrite another
snapshot. Every file-share entry checks the current
final component with lstat before presenting the system sheet. A missing file
reports its filesystem error; links, directories and special files are rejected,
including when a preview failed or an item changed after scanning. This check does
not freeze a file while the system later reads it. The
Exported tab remembers earlier output locations. Active output cannot be deleted or
shared until its job finishes, including the CLI's sibling `ZIP.UUID.tmp` while the
archive is being written. A failed export leaves its files available for inspection.
Repeated directory-share taps while archiving are coalesced. If navigation or another
presentation makes the page unavailable before completion, its temporary archive is
removed without trying to present a second or invisible share sheet.
Cleanup records the exact snapshots created by this process; a user directory
with a similar name under the app's temporary folder is never treated as owned
merely because its name starts with HeaderDump-Share-.
Archive failures retain the directory name and filesystem explanation in the
page's empty state/footer even after navigation, another presentation or a later
successful scan. Starting the next archive clears that earlier share error;
only a visible top page without another presentation also shows an alert.
Settings rejects protocol control characters in output paths, including pasted tabs
and Unicode line separators, before saving a location that hdump would refuse.
New output-folder names retain complete Unicode scalars within a UTF-8 byte budget,
so a long Chinese app name plus mode/date/session suffix fits a filesystem component.
Dot-prefixed app/image names gain a leading underscore in their new output-folder
name so the folder and sibling ZIP remain visible in the Exported tab.
Export scans continue past an entry that disappears or becomes unreadable, so cleanup
of a temporary ZIP cannot hide later siblings. Other read failures remain in the footer.
The visible overview footer updates its active job title/progress on each changed
status notification, including while the job remains running. It resizes the footer
without rescanning files or replacing rows; directory action availability still
changes only when the running state changes.
An opened directory that is removed externally reports its read error when refreshed;
only overview roots that have not been created yet are treated as absent normally.
Deleting the currently opened directory returns to its parent only while that page
is still visible and at the top of its navigation stack. A removal finishing after
opening a child or switching tabs never pops a later page; file lists still refresh.
Deletion failures retain the filename and filesystem explanation in that page's
empty state/footer, including after navigation, another presentation or a later
successful scan. A new confirmed deletion clears the earlier operation error.
A failed recursive deletion triggers a new scan to show any partial removal;
only a visible top page without another presentation also shows an alert.
Confirmed deletions reserve their resolved path on the main queue until background
removal succeeds or fails. A new export whose output overlaps a reserved tree, or
another overlapping deletion, reports that the folder is still being deleted.
This prevents the app's own recursive removal from deleting a newly started export
after switching tabs or changing the output setting. Each operation releases only
its own reservation, even if the initiating page has gone away; unrelated paths
remain available. Directory-share entry and every direct file-share entry (including
the header preview and saved ZIP rows) check the same reservations. Archive completion
checks the original source again before presenting its temporary ZIP, and discards
that snapshot if the source is currently being deleted. These checks do not reserve
the tree for the duration of archiving or freeze files after the system sheet opens.
External filesystem changes are outside this app-local reservation.
Export-folder searches use the same cancellable background filtering and revision
checks as app/system catalogs. A large header directory is not compared on the UI
thread; clearing a query restores the current scan immediately, and results from
an older query or scan cannot replace it.
Header previews pin a nonblocking regular-file descriptor without following a final
symlink, read exactly its initial size (at most 8 MiB) in bounded chunks, and check
for extra bytes or a changed final size. Early EOF/growth produces a visible error
instead of an apparently complete truncated preview. Syntax colours are prepared on a cancellable serial
background queue, refreshed for theme/text size, and capped at the first 1 MiB / 50,000
runs; the complete accepted text remains readable, selectable and shareable.
Loading and read failures stay inside the preview page. A failure arriving after
switching tabs or opening another presentation remains visible on return instead
of relying on an alert from an offscreen controller.

Pillow regenerates the checked-in opaque RGB icons: `python3 impl/app/icon/make_icon.py`.
The icon's indigo brand fill is `#2C49AE`, with white text contrast above 4.5:1; light and
dark accent text, secondary text, warning text and syntax colours use matching contrast.

No builds or device execution were performed when writing this app. Validate on a
RootHide iOS 15/16 device: JSON loading, encrypted badge and ipsw rejection, image
selection, both export modes and progress, header viewing, ZIP sharing, Filza, deletion,
custom output folders, English/Chinese, light/dark, VoiceOver and larger text sizes.

Buttons and rows use native highlight plus selection feedback; Reduce Motion disables
the extra fade. The active job locks mode selection, exposes `WARN` details, labels
successful results with warnings without assuming an image was skipped, and offers
Stop Export. A private socket on hdump's stdin tells its root supervisor to
cancel and clean up; the app does not need permission to signal a setuid process.
The cancellation send retries EINTR, so a signal cannot silently discard the
single request after the Stop Export button enters its waiting state.
Background time expiration uses the same cancellation path. Validate cancellation
during direct spawn, FrontBoard fallback, and ipsw before relying on device cleanup.
