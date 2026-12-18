# hdump CLI integration

Compile all CLI `.m` files plus `HDumpRuntime.m`, `HDHeaderGenerator.m` and
`HDTypeDecoder.m` into hdump. Compile those three runtime files together with
`HDInjection.m`, `HDInjectionScheduler.m` and `HDumpFiles.m` into libhdumpruntime.dylib. Use ARC, blocks,
Foundation, libobjc, libSystem, libz, the RootHide headers/library, iOS 15 or newer,
and `-fno-ptrauth-objc-class-ro` for arm64e. The package script includes every
runtime `.m` file in the injected dylib; the scheduler supplies its launch gate
and independent watchdog. Do not link HDInjection.m into hdump.

The package installer must sign both binaries, install the runtime as root:wheel
with mode 0755, and install hdump as root:wheel with mode 4755 (chown before chmod).
Only root/mobile callers are accepted. The root supervisor launches fixed,
precomputed jobs; output workers permanently drop real/effective/saved UID and GID
and supplementary groups to mobile:mobile. Direct spawns try the mobile persona
before dyld initialization, then retry as root if the persona attempt fails.

`hdump dump --mode runtime|ipsw <target> [-o DIR] [--image NAME] [--zip] [--decrypt]`
accepts `--decrypt` as an experimental opt-in for encrypted static input. Without
it, encrypted images fail with `<name> is encrypted. Re-run with --decrypt
(experimental) or use --mode runtime.` The flag is preserved across worker re-exec.
Static exports create the empty output directory and `.hdump-decrypted` as mobile,
then restore root in the supervisor. Before staging an encrypted `MH_EXECUTE`, it
enumerates processes with `proc_listpids`/`proc_pidpath` and compares realpaths;
a match fails with `<name> is running; quit it (or reboot userspace) before --decrypt.`

Decryption requires the nearest enclosing `.app` or `.appex` bundle and its
`SC_Info` directory. The supervisor creates a root-owned 0700
`.hdump-decrypted/.stage-<random>/<BundleDirName>/`, byte-copies the executable
under its original filename into a fresh vnode, and recursively copies regular
`SC_Info` files beside it. Symlinks and special files are rejected. Only the staged
copy is mapped with `PROT_READ|PROT_EXEC` and passed to `mremap_encrypted` (syscall
489 fallback); the original is never mapped. Mapping the installed main executable
caused a PMAP_CS duplicate-platform-main-binary kernel panic on iOS 15.1.1 with
Dopamine RootHide/PPL. Quit the target before using `--decrypt`; this mitigation
still requires device validation.

Final copies are created exclusively, owned by mobile:mobile with mode 0644 and
cryptid cleared; the mobile worker passes those paths to ipsw without launching
the target. Fat files select the device-compatible arm64e/arm64 slice, also
selected with ipsw's `--arch` flag. The entire private staging tree is removed on
success and failure, including exception unwinding; partial output copies are
removed on failure.

`--launcher auto|spawn|fbs` defaults to auto; a failed direct spawn falls back to
FrontBoard for application executables. The supervisor writes a root-owned 0644 request under jbroot's
`/usr/lib/hdump/requests/<bundleID>.json` (directory 0755),
copies the runtime to `/Library/MobileSubstrate/DynamicLibraries/zzzHeaderDumpRuntime.dylib`
and writes a bundle-only XML filter beside it (both 0644). The runtime uses
`CFBundleGetIdentifier` and `jbroot()` to read its request, accepts it for less
than 120 seconds, and writes into `tmp/hdump-<token>` in the app's data container.
The launch also requests `DYLD_INSERT_LIBRARIES` through FrontBoard's debug environment,
pointing to the same temporary runtime copy. This is an additional injection attempt;
the service may discard debug options, so it does not prove that a disabled jailbreak
injection setting is bypassed. A null or unavailable client-port API uses the port-less
openApplication selector when available. If no runtime session appears, the timeout
diagnostic identifies the missing runtime and suggests checking injection or using ipsw.
The mobile worker copies only precomputed image directories, session JSON files
and the session's `.terminal` directory. It copies terminal status before image data
using pinned directory descriptors, rejecting symlinks and special files. It
checks each file's inode/size after opening, copies only that observed byte count,
and rejects truncation, extra bytes or a changed final size. It also
reads container progress while FrontBoard runs. Progress changes include the
current image name as well as the completed count: starting the next image is
forwarded even when it shares the previous image's completion count. Identical
snapshots remain suppressed. Counts must be non-boolean numbers with exact integer
values: done lies within the requested image count and total equals that count.
Malformed snapshots are ignored without changing the last published progress or
preventing a later valid record and the supervisor's completion reply.
The supervisor only launches and
always removes the request and temporary tweak, including on launch errors, timeout or SIGINT/SIGTERM. Stale
requests and `zzzHeaderDumpRuntime.*` are cleared before each FrontBoard job.
Requests live in jbroot:/usr/lib/hdump/requests (root:wheel directory 0755, files 0644),
so a mobile caller cannot redirect privileged writes through its cache directory.
The injected library verifies root ownership and refuses writable request files.
The supervisor also requires root-owned state/tweak directories without group/other
write access; compatibility symlinks for the tweak directory remain supported.
Only explicit extension launch refusal (RootHide rc=202, permission/format/platform
refusal, or FrontBoard's unsupported appex launch) is reported as WARN/skipped.
Both supervisor and worker identify an extension from the executable's immediate
parent bundle, comparing `.appex` without case sensitivity as discovery does.
An `.appex` ancestor above a main `.app`, or a similar suffix such as `.appex-backup`,
cannot make that application's launch failure skippable.
Plan mismatch, IPC, timeout, signals, output collection and header-manifest errors
remain fatal even for an extension; they cannot produce a successful partial export.
Cancellation received while the jailbreak spawn hook creates a suspended injection
child is checked before SIGCONT; that child is killed and reaped without resuming
its initializers, and the supervisor retains the signal's exit status.
If a fatal injection error is followed by a container collection failure, its original
status (including 124 or 128 + signal) is retained and the collection error is added
to the diagnostic. A collection failure after a successful or skippable launch remains fatal.
FrontBoard jobs take an exclusive lock in the root-owned installed runtime directory
before touching shared requests/tweak files. A concurrent fallback fails with code 75
and a retry message; it never cleans another supervisor's active injection files.
Reading/writing the temporary FrontBoard runtime/filter or cleaning state files
fails with 74 and retains the operation, full path and Foundation explanation.
Malformed requests or an unencodable filter fail with 65. Cocoa error numbers
are not transported as CLI exit codes; cleanup retains an earlier launch failure.
The original environment-based injection path remains available for direct spawns.
RootHide's spawn error 202 can leave a created, already terminated child. Both the
app bridge and CLI worker re-exec reap that PID, as the injected-launch path does.

stdout contains list data or version text. stderr contains PROGRESS d/t item,
OK directory, ERR message and optionally ARCHIVE path.
List/version output checks both flush failures and a previously recorded stream
error. Text lists also stop at the first failed printf, before another row can
replace errno. Text/JSON list EPIPE from an early-closing reader exits quietly
with 0; other stdout failures return 74 with ERR. Version output failures remain 74.
Discovery now checks SIGINT/SIGTERM at application/image/system directory boundaries,
between entries, during inventory merging/name matching, and after sorting. It
returns no partial inventory when cancelled; explicit app/cache-path resolution
cannot turn that cancellation into a fallback success. Nested unreadable/missing
directory tolerance and the existing depth/count limits remain in place. The
shared-cache API call, an individual filesystem/Mach-O call and sorting must return
before the next cooperative check; no fixed cancellation latency is claimed.
List commands also consume SIGINT/SIGTERM after inventory calls, between metadata
and text rows, after JSON serialization and at final output handling. An observed
interruption returns 130/143 with ERR, taking priority over a simultaneous EPIPE
or discovery/write error; an in-progress filesystem API must return first.
Lists also register the optional UI stdin socket before discovery, so the app's
failed-read cancellation request reaches those same checks. Dump subscribes before
target discovery too, so Stop Export can be observed before a supervisor/helper
is launched; a re-exec worker inherits no UI-monitor environment switch.
This remains cooperative;
no socket monitor can interrupt an in-progress filesystem call or blocked write.
The help command checks its stderr output as well and returns 74 if it cannot be written.
Dump completion also checks the stderr protocol stream. Failed status writes return
74 while retaining generated files; an ERR cannot be delivered through a broken stream.
Child stdout and injected targets' stderr are suppressed. Injected targets wait up
to 30 seconds from injection entry for app launch, including main-queue scheduling
and request preparation (extensions wait for their main run loop), then dump
on a serial utility queue with a 20-second cooperative metadata budget and a
25-second independent watchdog. The supervisor kills an unfinished injected target
after 60 seconds; FrontBoard has its separate launch submission wait, and worker
IPC permits 100 seconds. ipsw has a 300-second limit. Cancellation returns 128 + signal and
timeout returns 124. ipsw stderr is drained through a private pipe with a 32 KiB retained prefix. On
failure, a bounded, single-line diagnostic (without ANSI colour escapes) is included
inside hdump's ERR message; helper output never becomes independent protocol records.
Interrupted reads retry, temporary EAGAIN waits for more data, and permanent
diagnostic-pipe read errors terminate/reap the helper and fail with 74 plus the
system cause and captured prefix. They cannot turn into a successful export;
cancellation still takes precedence with its signal status.
The same absolute helper/injected-child deadline is checked after waitpid reaps
the child and after the final diagnostic drain. A successful exit observed too
late is still 124; this path does not signal a reaped PID or its old process group.
A retained prefix ending inside a UTF-8 character discards that incomplete tail before
decoding, so earlier Chinese diagnostics remain readable within the same bound.
A supervisor watchdog also limits local system-image runtime
metadata exports to 30 seconds, including framework initializers that do not return. The
worker has its own process group; cancellation allows one second for cleanup before
killing the group. Output directories must be empty and mobile:mobile owned;
existing archives are never overwritten. Partial output is retained on failure.
Default output names beginning with a dot gain an underscore prefix, matching
the app's automatic naming rule so its export browser can discover CLI results.
An explicit `-o` path keeps the user's chosen name, including a leading dot.
Creating an output directory fails with 73, and reading that directory fails with
74; both diagnostics retain the path and Foundation explanation. Cocoa filesystem
error numbers are not reused as CLI exit statuses.
The worker's runtime session-directory creation also uses 73. Failure to remove
the temporary container tree after successful collection uses 74. Both retain
the full path and filesystem explanation; these errors remain fatal, and an
earlier fatal launch/timeout/cancellation still takes precedence in the caller.
Signal-based cancellation preserves 130 for SIGINT and 143 for SIGTERM in preflight,
decryption, FrontBoard, collection and ZIP result handling as well as supervisor waits.
An explicit stop request also keeps its signal status if the supervisor's worker
cleanup crosses the metadata or finalization deadline. A timeout without an
observed cancellation remains 124.
FrontBoard launch waits check cancellation every 100 ms, including the previous-process
and PID waits. Cancellation is checked again after client-port creation and before
submitting either launch selector. Every return/exception after submission captures an observed new PID
for cleanup, including a service error reply, and releases the launch client Mach port.
The first ESRCH while terminating or probing the previous app ends that wait;
the released PID is never probed again there. EPERM cannot establish exit, and
an observed cancellation still prevents submission. The existing new-process
lookup continues to require a positive PID different from that old number;
these observations do not pin an identity against reuse before its first exit.
The 20-second response budget starts before invoking the submission selector and
is checked again after the semaphore reply and its error snapshot. A synchronous
submission or callback observed at/past that deadline returns 124; cancellation
keeps 128 + signal. This rejects late responses, but cannot interrupt a private
synchronous service call that never returns; outer supervision remains necessary.
The supervisor terminates the new PID observed before cancellation and
removes its request/tweak through the normal finally cleanup. A late callback has no
process side effects after the cross-process lock is released; FrontBoard has no
verified API here to withdraw a launch already submitted to the service.
Completion collection waits one second after the first ESRCH observation of its
target PID; that observation immediately releases the PID used by cleanup. The
grace has its own confirmed-exit state, so a later reused numeric PID is neither
probed nor killed, including on cancellation or timeout during that grace. An
early done marker cannot make the supervisor kill a live finalizer.
If launch returns no PID, complete plus its receipt or a timeout record
must remain present for one second, and disappearance resets that fallback grace.
Normal confirmed completion sends no further kill to the old PID. Cancellation
and the 60-second export deadline still terminate a target whose exit has not
been observed. The mobile
worker validates terminal status before summary/done; runtime and collection
timing still require device validation.
The FrontBoard collection wait checks its original 60-second deadline after
container reads and the PID/marker readiness decision. A stable completion at or
past the deadline cannot become success. An observed exited PID is relinquished
even on that failure path; a known-live target remains available for termination.
The Mac supervisor fixture extracts this exact wait step, covering timely/exact/
late observations with and without a PID, a slow exit probe, cancellation and the
existing collection grace; it does not call FrontBoard or signal a real target.
A separate Mac fixture drives this production launcher with a fake FBSSystemService:
success, NSError, submission/PID exceptions and cancellation check PID handoff and
Mach send-right release through both selectors. Valid/null/missing port APIs and
no fallback, injection environment forwarding, and cancellation during port creation
are included. It starts no application and cannot verify device service behavior.
Experimental decryption checks cancellation during process enumeration, executable/
SC_Info copy and page writes, and before executable mapping/decryption. It cannot
interrupt a kernel call already in progress; normal cancellation unwinds the private
staging tree and removes an incomplete decrypted copy.
If the first staged executable mmap or encrypted remap fails with EPERM, hdump
checks CS_DEBUGGED and, if needed, uses a private child with only PT_TRACE_ME and
_exit before checking the actual parent flag. Permission preparation polls waitpid
with a two-second monotonic deadline and cancellation checks. Stopped/failed children
cannot authorize a retry; pending children are killed individually and reaped before
staging cleanup. A reaped PID is never signalled. The original mapping/remap error is
retained alongside setup failures (77 denied, 124 preparation timeout, 71 system
failure; cancellation keeps 128+signal). No private ptrace header is required.
This guard cannot interrupt a kernel call or force the killed child's reap to return.
The Mac fixture extracts this exact helper and substitutes process/syscall boundaries
for 19 status, cancellation, wait, cleanup and late-completion cases; it never runs
ptrace, fork or encrypted mappings. Actual AMFI/PPL behavior remains unverified.
The output supervisor also checks its current metadata or 300-second finalization
deadline after reaping the worker. Completion observed after that same deadline is
124 even if the worker exited successfully or with another status; an observed
SIGINT/SIGTERM still takes precedence. This path never signals an already-reaped PID.
Four Mac scenarios use a real host worker/socket/finalization handshake and advance
only the host clock at the real waitpid return (metadata, successful/failed
finalization and simultaneous cancellation). They do not run target metadata.
ZIP creation enumerates input incrementally, reports enumeration failures, and checks
cancellation between entries and read chunks. Root and child directories have explicit
UTF-8 entries with Unix/DOS directory attributes, so empty folders survive extraction;
the ZIP32 entry limit includes directories. Each file is copied only to its observed
size; early EOF, extra bytes or a changed final size fail without following a growing file.
Sibling archives keep the original leaf plus `.zip` for names up to 210 UTF-8 bytes.
Longer leaves use a complete-scalar prefix (at most 140 bytes), `-`, the full
SHA-256 of the original UTF-8 leaf, and `.zip`. This reserves the full
`.UUID.tmp` suffix within the filesystem's 255-byte component limit. The archive
contents retain the full original directory name; `ARCHIVE` reports the actual
destination. Existing archives are never replaced, including for shortened names.
Cancelled archives remove their temporary
file and return 143; generated headers remain available for inspection.
After all metadata jobs complete, the worker requests a checked finalization transition.
Summary/ZIP writing then has its own 300-second supervisor deadline, so time spent
archiving headers cannot consume the 30-second metadata window. The supervisor rejects
early, repeated or expired transitions and a zero exit without finalization.
A clean IPC EOF is accepted while the worker returns its exit status; an incomplete
message still fails. If the worker remains alive for one second after closing IPC,
the supervisor kills its process group and reports code 71 instead of waiting indefinitely.
An interrupted poll retries. Other poll errors terminate and reap the worker,
close IPC and report code 71 with the system explanation; a worker that ignores
SIGTERM cannot leave an export spinning without an active metadata deadline.
Helper and output-worker waits accept only an exited or signalled wait status
as termination. Darwin may report a traced stop even without WUNTRACED; that
intermediate status keeps the original cancellation/deadline loop active rather
than reporting completion while the child still exists. Blocking cleanup after
SIGKILL also waits past intermediate statuses until termination or a wait error,
including the RootHide rc=202 and cancelled-suspended-spawn paths. This does not
add a hard bound to an individual kernel wait or resume a stopped target.
The CLI entry point uses that same cleanup for a worker already killed by the
RootHide spawn hook before rc=202; both IPC sockets close first, and the launch
failure still reports ERR with exit code 71.
Worker-side injection and finalization reply waits also retry EINTR. A permanent
poll failure returns 71 with its system cause. Injection responses have a
100-second deadline and finalization responses a two-second deadline; either
expiry returns 124, including a finalization reply delivered after poll or its
body read crossed that deadline, and an injection reply whose progress snapshot
or body read crossed its existing deadline. Cancellation keeps its signal-based status,
and an ordinary disconnected finalization response remains 71.
If a Foundation/private-service exception escapes a job, the supervisor terminates
and reaps its output worker, closes IPC and returns 70. FrontBoard's inner finally
still removes its injection state before that outer cleanup.
Injected summaries have a separate 64 MiB bound; progress/request JSON keeps its
smaller 8 MiB bound and done markers 1 MiB. Oversized manifests produce a clear error
suggesting --image, and headers remain in the output. JSON reads reject growth or
truncation while reading, final symlinks and special files without blocking.
Malformed JSON uses input exit code 65; JSON write failures use I/O exit code 74.
The filename and Foundation explanation remain in the diagnostic, while Cocoa's
error numbers are not treated as CLI exit codes (or reduced to software error 70).
The UIKit bridge optionally supplies a socket on stdin with `HDUMP_CANCEL_STDIN=1`.
The dump supervisor or directly executing list command monitors it; a byte or
disconnection requests cancellation as SIGTERM. Interrupted receives retry immediately; a temporary not-ready result waits
for readiness again. A permanent receive failure also requests cleanup, since that
socket can no longer deliver Stop Export. Separate Mac fixture invocations exercise
the production monitor with real sockets and injected receive faults; no signal state
or dispatch source carries between cases. Terminal invocations keep their existing
stdin/signal behavior.
The supervisor and re-executed worker unblock SIGINT/SIGTERM when installing their
cleanup handlers. Worker spawn starts with an explicit empty signal mask/default
dispositions, so a caller's blocked signals cannot silently disable cancellation.
Cleanup setup also restores SIGCHLD's default disposition, removing inherited
SIG_IGN/SA_NOCLDWAIT so worker/helper exit codes remain available to waitpid.
Helper/injected spawns check pending cancellation before launching or retrying a
persona, and automatic FrontBoard fallback is suppressed after cancellation. A
helper finishing at the same time cannot replace an observed cancellation with 0.
Local runtime workers preserve stderr as a dedicated close-on-exec status stream,
then redirect ordinary stdout/stderr to /dev/null before dlopen. Target library
initializers and background threads cannot accidentally turn their logs into
PROGRESS/OK/ERR records or fill the app's stdout buffer. hdump progress, metadata
warnings and final/error records keep the original status channel; its write
failures remain errors. This redirection lasts until that worker exits.
Worker IPC messages use nonblocking transfers with bounded completion after poll
readiness. Each individual request/reply transfer rechecks its original one-second
deadline and cancellation after the last send/recv returns. A complete but late
message remains an IPC failure (71); the outer finalization/injection response
deadlines retain their existing 124 classification when those longer waits expire.
A late successful send is not retried, because its bytes may already be delivered.
The re-exec channel is validated as a connected Unix stream at fd 3,
uses a UUID session seed, and becomes close-on-exec before any target/helper spawn.
Each request includes a SHA-256 digest of its canonical job JSON. The supervisor
compares it with its original plan before launching; changed/reordered app images
fail explicitly. Image enumeration is sorted and bounded across recursive levels.
Fixed-size supervisor error replies truncate at a UTF-8 boundary, preserving the
available prefix of long Chinese paths instead of discarding the whole diagnostic.
Application image enumeration rejects broken top-level directories and more than
4096 images. Nested unreadable/changed directories, vanished entries and subtrees
past depth 10 are skipped; localization and signature-resource trees are excluded.
This keeps other images available on device while leaving the skipped disk subtrees
outside the resulting plan. The selected input is validated again before export.
Absent optional Frameworks/PlugIns directories are allowed; a missing/invalid main
executable is rejected before collecting dependent images.
Extension bundles include their root-level dylibs and nested Frameworks/PlugIns;
each image keeps its nearest extension executable as the runtime injection host.
Runtime summaries include each requested path and a generated-header manifest.
After injection the worker checks image order/identity, header counts, unique safe
filenames and the presence/ownership of every nonempty .h before accepting success.
Header counts must be numeric integers equal to the manifest length; booleans and
fractions are rejected. Names must be unique UTF-8 .h leaves without control
characters, including NUL, so a JSON name cannot be truncated by a C filesystem call.
Failed injected summaries carry a numeric errorCode alongside the diagnostic.
Each fresh injected session first creates an exclusive `.terminal` directory
and a closed `pending.json` token record. Finalization stages it as `finishing.json`
after summary/done, then records its post-stage monotonic clock in `checked.json`.
An observation at or past the 25-second deadline expires the session with 124.
A timely receipt precedes the final `finishing.json` -> `complete.json` rename.
The watchdog competes for either pending or finishing by renaming it to `timeout.json`;
it cannot revoke an already published complete record. The worker requires exactly
one regular, token-matching final record, no pending/finishing record, and a matching
receipt with finite nonnegative numeric (not boolean) deadline/clock fields. A zero
deadline is reserved for ordinary failure/fixture paths without a metadata budget.
A timeout winner returns 124 even if provisional summary/done still say success;
a matching 124 failure summary may refine its reason. Missing/pending/conflicting
terminal state or missing/invalid receipts fail, including legacy sessions without this protocol. Install
the CLI and runtime from the same deb. The terminal directory is collected before
headers so an incomplete image copy cannot replace a known timeout with I/O 74.
After an observed app exit, an absent terminal directory or done marker names the
executable and explains that injection may not have run or launch may have crashed;
check the device crash log and install the CLI/runtime from the same deb. Pending,
conflicting or unsafe records retain their validation errors. Malformed JSON still
returns 65, marker I/O errors return 74, and a committed timeout takes precedence
even when done/summary are absent. A dangling symlink is not an absent record.
The done marker and summary must have matching job tokens and the same exact
boolean state. The injected producer emits JSON true/false explicitly; the reader
also accepts legacy numeric 0/1, while other numeric values are invalid.
After checking the token and both failure states, direct-spawn and FrontBoard
collection preserve that status (for example, 74 for header output I/O). Legacy,
boolean, zero, fractional or out-of-range codes fall back to 70. Ordinary injected
failures exit 70 to request detailed marker collection. An explicit runtime timeout
exits 124 even if its diagnostic cannot be encoded or written; a valid timeout
record can refine the CLI's message, while a different failure record cannot
override an existing timeout status. If the first timeout-summary serialization
fails, the fallback summary retains errorCode 124 and the original timeout cause,
since FrontBoard can only read the files. If both serializations fail, no done
marker is published and the injected process still exits 124.
The injected 25-second absolute deadline
starts when the launch gate switches to metadata and also covers summary
serialization and writing. The finalizer checks before encoding, after encoding
and after the summary and done writes; expiry withdraws any just-written done
marker and replaces the summary and marker with bounded failure records, even if
timer delivery is delayed. The independent
watchdog first claims timeout before reporting or terminating; final terminal
commit makes a late timer inert. Its independent one-second backstop performs no
filesystem work and still exits if claiming/reporting is stuck. After staging,
receipt I/O and final publication also have a separate one-second exit backstop,
including a writer stalled after its receipt is visible. The 25-second budget is
checked after staging; this bounded final publication does not make clock reads,
filesystem renames and process exit one atomic operation. Terminal records
govern provisional summary/done, rather than trying to atomically publish both
JSON files and process exit. Filesystem stalls, collection and device lifecycle
behavior still require CI/device validation. A runtime failure never becomes a skippable
launch refusal.
Bounded `WARN` lines surface metadata limitations to the UI. Each image retains
the first 256 distinct warnings and a suppression marker in summary.json; repeated
limitations do not consume slots that could hold a later different error.
Class/protocol headers import their adopted protocol files.
Runtime header leaves longer than 255 ASCII bytes use the first 160 bytes plus
the full original leaf's SHA-256 and `.h` (227 bytes total). Class, protocol and
external-category files, local superclass/protocol imports and the manifest all
use that mapping; declaration identifiers retain their complete runtime names.
Ordinary names and exactly 255-byte leaves retain their original spelling.
Failed writes of class/protocol/category headers or the shared decoded-type header
return HeaderDump I/O code 74 with the filename and Foundation explanation. Already
generated headers remain available; Cocoa filesystem error numbers are not CLI
exit codes.
The shared decoded-type header imports objc/objc.h and forward-declares NSZone's
known opaque typedef, without importing the entire Foundation umbrella. A dumped
Foundation class such as NSString or NSProxy must not be predefined by that
umbrella. Classes with an external NSObject/NSProxy superclass and categories on
those roots import the specific SDK root header as needed; local superclass
imports continue to use the generated file. Other external owners still need
their declaring headers.
The known objc.h/stdbool.h macros bool/true/false/YES/NO/nil/Nil and Clang's
__strong/__weak/__autoreleasing/__unsafe_unretained plus Darwin's
__nonnull/__nullable/__null_unspecified aliases cannot be emitted
as declaration names or selector keywords: preprocessing would expand them or
silently change their identity. Such runtime members/protocol/category names are
omitted with warnings, and macro-named custom accessors use the ordinary accessor
fallback. Typedef spellings such as BOOL/SEL/NSZone remain legal member names;
their restriction applies only where a class declaration would conflict. Prefixed
aggregate tags and suffixed field labels can retain the original macro spelling.
Before runtime headers are published, case-insensitive filename collisions also
receive deterministic digest aliases. All original leaves are reserved before
assigning aliases; superclass/protocol imports, the shared-types import and the
manifest use the same final mapping. Both case-sensitive declaration identities
survive on common case-insensitive export volumes. Ordinary filenames and the
existing long-name digest format stay unchanged; each renamed leaf is reported
in warnings. This mapping applies to the runtime generator.
The same exact-name filter covers Clang's object-like context macros __LINE__,
__FILE__, __DATE__, __TIME__, __COUNTER__, __FLT_EVAL_METHOD__, __BASE_FILE__,
__INCLUDE_LEVEL__, __TIMESTAMP__, __FILE_NAME__ and the module-dependent __MODULE__.
They expand without parentheses even in a member or selector position. Named
object types use id while retaining valid protocols; similar ordinary names
with additional prefix/suffix characters remain available. This is a known-name
filter, not a complete inventory of macros a client may define before importing.
Merged category properties and runtime-added protocol properties can contain
duplicate names. Each instance/class scope keeps the first runtime entry (matching
class_getProperty lookup order) and reports omitted duplicates, so they cannot
become repeated declarations in one interface. Class and instance properties may
still share the same name.
Accepted writable object properties declare their own setters: runtime methods
erase the named class to id, which can conflict with the implicit property setter.
Setter suppression uses the emitted property's validated type and first valid accessor,
including the default accessor fallback; skipped/readonly/duplicate properties cannot
hide an independent method. NSObject protocol properties already provided by the SDK
are not redeclared from lossy class metadata (notably hash's NSUInteger encoding).
Protocol method descriptions are deduplicated separately for class and instance
selectors across all sections. The first representable required declaration wins
over optional metadata for the same selector; optional-only methods stay optional.
Omitted duplicates report the protocol, selector and scope in metadata warnings.
Generated protocol definitions locally scope Clang's duplicate-protocol warning so
Foundation-declared protocols (for example NSCopying) can coexist with the exported
metadata. The dumped definition remains in its own file for inspection; other compiler
diagnostics and declarations outside that protocol keep their normal warning settings.
Apple libobjc's protocol_copyPropertyList2 does not return optional property descriptors.
Available optional getter/setter method descriptions are emitted under @optional; missing
property attributes cannot be reconstructed from those method signatures alone.
An object setter listed in a different requirement section from its available property
keeps that method's runtime requirement and +/- scope. Its parameter uses the accepted
property type, with a comment and warning explaining the recovery. Omitting it would
let Clang synthesize the property's requirement; emitting its erased id parameter could
conflict with a named-object property. Same-section setters continue to use the property
declaration, and duplicate method entries do not add duplicate declarations.
Missing property type metadata, invalid custom accessors and an exceeded attribute
limit produce warnings alongside declarable fallbacks, rather than silent omissions.
Repeated type attributes keep the first encoding, matching libobjc's attribute
lookup, with a property-specific warning. An invalid first type retains its
annotated fallback instead of silently adopting a later conflicting type.
Repeated custom getter/setter attributes retain only the first valid accessor of
each kind and report duplicates. libobjc looks up the first matching key, whereas
Clang's property parser replaces earlier getter/setter names; emitting each key
would silently change its meaning. Invalid keys are ignored with a warning so a
later valid accessor can be recovered; otherwise the default accessor remains.
If readonly metadata also names a setter, the conflicting setter stays in a
comment and warning instead of producing Clang's readonly/setter diagnostic.
Unrepresentable selectors and selectors above the 256-argument limit are omitted
with a specific warning; legal empty keyword pieces such as combine:: remain.
Declaration names also exclude C/Objective-C language keywords: invalid property
and ivar names are omitted with warnings, and unrepresentable object type names
fall back to id without emitting invalid class/protocol forward declarations.
Class positions also exclude the generated preamble's runtime typedefs and
macros (such as id, Class, SEL, IMP, BOOL and NSZone). Named object encodings
that conflict use id while preserving valid protocol qualifiers; conflicting
runtime classes/categories are skipped and superclass clauses are omitted with
a reason. Typedef spellings remain valid property/ivar/selector identifiers.
Keyword selectors such as int: or return remain legal, as do prefixed aggregate
tags and field labels that are made unique with an index suffix.
Aggregate values and pointers use explicit C tag spellings such as `struct HD_Point`
and `union HDUnion_Choice`, including inside arrays and atomic types. The shared
header forward-declares those tags without adding ordinary typedef aliases, so a
real ObjC class named HD_Point can still have its own @class/interface and object
properties. Named and anonymous aggregate identities, layouts and dependency order
remain distinct; discovering a class later cannot invalidate an earlier declaration.
Selector validation follows Clang's keyword subset; tokens such as _Atomic and
__attribute__ cannot become method names or custom getter/setter pieces. Invalid
methods are omitted with warnings; invalid custom accessors use the property defaults.
Object protocol qualifiers require a closing angle bracket. Incomplete groups are
omitted; empty groups/names and trailing text warn, while completed valid groups
are retained without duplicate protocol names.
Metadata traversal limits also report truncation: 65536 members/adoptions per
section, 65536 collected protocols with depth 64, and one million entries in each
top-level inventory. Missing required generated imports still fail the export.
The three top-level runtime copies (image class names, global classes and global
protocols) are freed even when a metadata deadline or exception unwinds their scan.
Nested class/category methods, ivars, properties and attribute tables, along with
protocol adoption/property/method tables, also release their runtime copies through
exception cleanup. Each table checks the budget after its copy, including empty
tables. Per-entry checks also precede omitted protocol methods/property setters,
duplicate class methods and inherited NSObject property omissions, so a table of
skipped declarations still participates in cooperative checks and background yields.
Class entries remain unretained runtime pointers; freeing these arrays does
not message or initialize the targets. Generated declarations still have no fixed
memory bound, and an in-progress runtime query must return before cleanup can run.
Zero-width `b0` bitfields remain unnamed alignment barriers in aggregate layouts;
runtime encodings do not preserve the original bitfield signedness/storage type.
Clang's `t`/`T` scalar encodings retain signed/unsigned `__int128` values in ivars,
aggregates and method signatures rather than degrading to pointer-sized placeholders.
Read-only qualifiers propagate through pointer/array layers to their leaf, including
the `r^[3i]` encoding for a pointer to an array of const int.
Nested array dimensions also check a known minimum byte size against Clang's
61-bit limit before multiplication. An already oversized array layer becomes an
annotated `void *` with a warning, while surrounding pointer/array layers remain.
Scalar, complex, pointer and atomic element bounds participate; pointers restart
at pointer size. This is not full aggregate layout validation: record padding,
bitfields and other unknown layouts are not estimated, so this guard alone cannot
prove every generated array is declarable. Ordinary dimensions keep their bounds.
The `A` encoding retains C11 `_Atomic(...)` values and complete aggregate layout
dependencies, including a pointer to an atomic aggregate (which still needs its layout);
invalid atomic combinations are annotated and warned rather than emitted as invalid types.
The `j` encoding preserves Clang's integer complex types as well as floating-point
complex types; invalid component types warn and fall back to an annotated pointer.
Pointers to object storage (`^@`, including nested/array pointees) use an explicit
`__unsafe_unretained` qualifier with an annotation and summary warning. Runtime
encodings erase ARC ownership; this fallback makes ivars/fields/results declarable
without claiming to recover the original ownership or inferring autoreleasing in
method parameters. `Class *` keeps ARC's existing implicit unsafe ownership.
Constant object-array method parameters also lose element ownership in their
encoding, while keeping their bounds. They use the same annotated unsafe fallback
and a separate warning, including nested arrays and Class elements; ARC checks
the array declaration before it adjusts the parameter to a pointer. Ordinary
object ivar arrays and non-object parameters keep their existing declarations.
Explicit method-family attributes are also absent from runtime encodings. An
instance method with an init-family selector returning `Class` gets an annotated
`objc_method_family(none)` fallback and a warning, because ARC rejects `Class` as
an init result. Lowercase continuations such as initialize and class methods keep
their existing declarations.
Named-object init getters also need that fallback when their return class is
known and unrelated to the declaring class in either inheritance direction.
Properties preserve that named type even when a real getter's method encoding
has erased it to id; accepted property metadata supplies the fallback declaration
before the primary interface ends. The generated source carries the unavailable
family annotation and a warning. Hierarchies are queried with runtime C APIs and
unsafe Class references only. Related classes, id, unknown classes and named-object
protocol getters keep their existing family inference; protocol declarations have
no receiver class to compare. The original and Foundation-preimported Mac header
gates cover real dynamic properties and an implemented getter, pending CI execution.
An exact instance `dealloc` with a non-void result cannot be declared under ARC;
its original signature is preserved only in a comment with a specific warning.
Valid void dealloc, class methods and other selector spellings remain declarations.
Properties also create implicit getters even without method metadata. An instance
property whose effective default/custom getter is `dealloc` stays in a comment
with a property-specific warning, retaining its attributes and dynamic annotation;
ARC requires a void getter result, which cannot be a property type. Class properties
and properties that use a different getter retain their declarations.

Device validation is required for Dopamine/RootHide injection and persona support.
`hdump list system [--json]` lists shared-cache images and system frameworks/libraries,
including nested frameworks. Name resolution uses this same inventory and requires a full
install path when several images match. An explicit `.framework` path first tries
its on-disk executable, then uses its validated `CFBundleExecutable` name for a
cache-only install path. A missing plist falls back to the bundle's basename.
Broken system roots and inventory counts above 100000 fail explicitly; short-name
resolution preserves those errors, while an explicit system install path can still resolve.
Unreadable or changing subtrees and entries are skipped, disk recursion stops past
depth 8, and localization/signature-resource trees are excluded. The disk inventory
therefore covers the readable bounded portion of those trees.
Missing optional roots and unavailable optional cache APIs retain the disk-inventory fallback.
Static shared-cache exports probe the five supported system/Cryptex paths in order.
Only a candidate that opens for reading under the current CLI credentials and is
a regular file is selected; nonblocking opens keep a FIFO with no writer from
stalling the search. Directories, special files, unreadable paths and dangling links
fall through. Compatibility links to readable regular files remain valid and return
the canonical path. With no candidate the CLI reports ERR/66; ipsw still validates
the cache format and its mobile process must be able to read the selected path.
Encryption inspection failure is distinct from a clear executable: list JSON uses
`encrypted: null` (and `cryptid: null` for image entries), text uses `unknown`, and
UIKit shows an unknown badge/detail. Framework install names remain discoverable
without standalone files, including cache images whose on-disk cryptid is unavailable.
Export preflight still validates actual input and never infers a decrypt opt-in.
App discovery includes jbroot's `/Applications`.
Missing optional app roots are allowed. Broken roots and more than 10000 discovered
entries fail; nested unreadable/changed directories and entries are skipped, including
a directory that vanishes or becomes a file between parent enumeration and recursion.
Discovery stops descending past depth 5, so deeper bundles may be absent from the list.
If discovery fails, an explicitly supplied `.app` path can still resolve independently;
an unresolved bundle identifier retains the discovery diagnostic.
Runtime loading can invoke target initializers. Loader errors retain the
explanation from each distinct path attempt, including
RootHide's translated host path. The same path is not loaded twice when no host
translation applies; the temporary assertion handler is restored on each attempt.
Metadata cannot recover stripped
category names, category-only properties, block/function signatures or Swift-only
classes; unavailable information is recorded as comments/warnings. Generated
headers referencing private superclasses or external category owners require
those declaring headers. ipsw must support `class-dump --headers --output --arch`.

Injected metadata never runs synchronously from the dyld constructor. The constructor
registers launch/active notifications without messaging UIApplication/UIScreen and
defers request preparation through the main queue before dispatching it to the
background; root fallback drops to mobile before app main runs.
It clears DYLD_INSERT_LIBRARIES before app main in both environment-request and
FrontBoard file-request launches, so child helpers do not inherit the injection.
Launch completion reaches the main queue, then the outermost main run loop must
become idle before metadata starts in the background. A nested startup loop cannot
open the gate; extensions require the same outermost idle boundary without a
UIApplication event. Target Class objects are held only as inert pointers, not retained in
Foundation collections. The generator checks the injected deadline between metadata
units and checks batches every 32 units and yields after roughly 5 ms of work. Target-side export inspects loaded images only;
unloaded images fail clearly with a suggestion to use ipsw rather than dlopen and
run more target initializers. The app actually launches and is terminated when the
export finishes. This fixes the observed construction-time UIScreen initialize
wait structurally; the discover 9.59.1 / iOS15.1.1 case still needs the new deb's
build evidence and device retest.
