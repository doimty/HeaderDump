# hdump CLI integration

Compile all CLI `.m` files plus `HDumpRuntime.m`, `HDHeaderGenerator.m` and
`HDTypeDecoder.m` into hdump. Compile those three runtime files together with
`HDInjection.m` and `HDumpFiles.m` into libhdumpruntime.dylib. Use ARC, blocks,
Foundation, libobjc, libSystem, libz, the RootHide headers/library, iOS 15 or newer,
and `-fno-ptrauth-objc-class-ro` for arm64e. Do not link HDInjection.m into hdump.

The package installer must sign both binaries, install the runtime as root:wheel
with mode 0755, and install hdump as root:wheel with mode 4755 (chown before chmod).
Only root/mobile callers are accepted. The root supervisor launches fixed,
precomputed jobs; output workers permanently drop real/effective/saved UID and GID
and supplementary groups to mobile:mobile. Direct spawns try the mobile persona
before dyld initialization, then retry as root if the persona attempt fails.
Static exports create the empty output directory and `.hdump-decrypted` as mobile,
then restore root in the supervisor to decrypt encrypted Mach-O images, including
`.appex`, using `mremap_encrypted` (syscall 489 fallback). New copies are created
exclusively, owned by mobile:mobile with mode 0644 and cryptid cleared; the mobile
worker passes those paths to ipsw without launching the target. Fat files select
the device-compatible arm64e/arm64 slice, also selected with ipsw's `--arch` flag.
Partial copies are removed on failure.

`--launcher auto|spawn|fbs` defaults to auto; a failed direct spawn falls back to
FrontBoard for application executables. FrontBoard uses no debug environment:
the supervisor writes a mobile-owned 0644 request under jbroot's
`/var/mobile/Library/Caches/HeaderDump/requests/<bundleID>.json` (directory 0755),
copies the runtime to `/Library/MobileSubstrate/DynamicLibraries/zzzHeaderDumpRuntime.dylib`
and writes a bundle-only XML filter beside it (both 0644). The runtime uses
`CFBundleGetIdentifier` and `jbroot()` to read its request, accepts it for less
than 120 seconds, and writes into `tmp/hdump-<token>` in the app's data container.
The supervisor copies results out as mobile:mobile and always removes the request
and temporary tweak, including on launch errors, timeout or SIGINT/SIGTERM. Stale
requests and `zzzHeaderDumpRuntime.*` are cleared before each FrontBoard job.
The original environment-based injection path remains available for direct spawns.

stdout contains list data or version text. stderr contains PROGRESS d/t item,
OK directory, ERR message and optionally ARCHIVE path. Child stdout/stderr are
suppressed so helpers cannot forge these records. Runtime jobs are killed after
30 seconds; ipsw has a 300-second limit. Cancellation returns 128 + signal;
timeout returns 124. Output directories must be empty and mobile:mobile owned;
existing archives are never overwritten. Partial output is retained on failure.

Device validation is required for Dopamine/RootHide injection and persona support.
Runtime loading can invoke target initializers. Metadata cannot recover stripped
category names, category-only properties, block/function signatures or Swift-only
classes; unavailable information is recorded as comments/warnings. Generated
headers referencing private superclasses or external category owners require
those declaring headers. ipsw must support `class-dump --headers --output --arch`.
