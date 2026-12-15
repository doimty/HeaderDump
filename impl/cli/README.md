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
and supplementary groups to mobile:mobile. Spawned targets receive the mobile
persona before dyld initialization; missing persona support fails the export.
No root-owned output is created or repaired by following user-supplied paths.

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
those declaring headers. ipsw must support `class-dump --headers --output`.
