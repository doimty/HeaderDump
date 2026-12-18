# HeaderDump — spec (2026-12-15)

RootHide (Dopamine RootHide, iOS 15–16, arm64e) tool that exports Objective-C headers of
installed apps, their plugins/frameworks, system frameworks and the dyld_shared_cache.
Shipped as one deb: an app (HeaderDump.app) + a command-line tool `hdump` that the app calls
and that users can also call from a terminal (NewTerm / ssh).

Reference project for layout, toolchain, packaging and UI style (read it, copy patterns):
/workspace/work/mntkit-ref/impl (Makefile, app/, daemon/, scripts/package-local.sh,
app/Sources/Theme.swift, app/Sources/NavyUI.swift) and /workspace/work/mntkit-ref/codemagic.yaml.
Build is Apple Xcode clang + swiftc on Codemagic (no theos). Arm64e needs -fno-ptrauth-objc-class-ro.
Only the RootHide scheme is required (iphoneos-arm64e); rootless optional, not needed now.

## Layout
- impl/cli/        `hdump` (C/ObjC), installed jbroot:/usr/bin/hdump
- impl/runtime/    libhdumpruntime.dylib (ObjC), installed jbroot:/usr/lib/hdump/libhdumpruntime.dylib
- impl/app/        HeaderDump.app (Swift, UIKit, MntKit house style — no SwiftUI, no monospaced fonts)
- impl/scripts/package-local.sh, impl/layout/DEBIAN/{control,postinst}
- impl/third_party/ipsw: build script fetching blacktop/ipsw at a pinned tag and building `ipsw`
  for ios/arm64 (GOOS=ios GOARCH=arm64 CGO_ENABLED=1 CC=xcrun iphoneos clang, -tags as needed),
  ldid-signed, installed jbroot:/usr/libexec/hdump/ipsw. If cgo/ios build is not possible, document
  why in docs/IPSW.md and make ipsw mode use an `ipsw` found in PATH (user-installed) instead.
- codemagic.yaml workflow `headerdump-roothide` (mac_mini_m2, xcode 16.4, brew ldid dpkg go), artifact out/*.deb,
  with a "Check package" step like MntKit's.
- README.md (Chinese), docs/DEVLOG.md.
- package id com.doimty.headerdump, Name HeaderDump, version 0.1.0, Maintainer/Author Doimty,
  Architecture iphoneos-arm64e, Depends: firmware (>= 15.0).

## hdump CLI
```
hdump list apps [--json]                    # bundle id, name, version, path, main executable, encrypted?(LC_ENCRYPTION_INFO cryptid)
hdump list images <bundle-id|path> [--json] # main exe + Frameworks/*.framework + PlugIns/*.appex + *.dylib
hdump dump --mode runtime|ipsw <target> [-o DIR] [--image NAME] [--zip] [--decrypt]
   target: bundle id, .app path, Mach-O path, or framework name in the shared cache (e.g. UIKitCore)
   default DIR: /var/mobile/Documents/HeaderDump/<name>-<mode>/   (resolved with jbroot()/rootfs as appropriate; it is a real path, not under jbroot)
hdump version
```
- Progress lines on stderr as `PROGRESS <done>/<total> <item>`, final `OK <dir>` / `ERR <msg>` so the app can parse them.
- Exit codes meaningful. Write files owned by mobile:mobile.
- Runs as root when needed: install as setuid root (postinst chown root:wheel, chmod 4755) and drop to
  mobile for writing output; or the app uses posix_spawn via a root helper — choose the simplest safe option and justify in docs.
- Entitlements: platform-application, com.apple.private.security.no-sandbox,
  com.apple.private.security.container-required=false, get-task-allow, task_for_pid-allow, run-unsigned-code.

## Mode 1: runtime (classdump)
Works on encrypted App Store apps because classes are read from the live process.
- System frameworks / dylibs / shared cache images: dlopen in hdump itself (via the runtime dylib code linked in or dlopen'd),
  walk objc_copyClassNamesForImage / objc_copyProtocolList and generate headers.
- App main executable and its frameworks/appex: launch the app suspended with posix_spawn
  (POSIX_SPAWN_START_SUSPENDED, or via FBSystemService/LSApplicationWorkspace openApplication and wait) with env
  DYLD_INSERT_LIBRARIES=<jbroot path of libhdumpruntime.dylib> and HDUMP_OUT=<dir>, HDUMP_IMAGES=<list>;
  the dylib's constructor only registers launch observation and queues request preparation; it must not
  synchronously walk runtime metadata. After UIApplication launch completion/activation has returned
  through the main queue and the outermost main run loop becomes idle (extensions require only
  that idle boundary; nested startup loops cannot open the gate), a serial background
  queue dumps requested already-loaded images to HDUMP_OUT, writes a done marker + json summary,
  commits its terminal token record, then _exit(0). A fresh exclusive .terminal/pending.json
  moves to finishing.json after summary/done. The finalizer records the monotonic clock
  observed after that staging rename in checked.json; an observation at/past the 300 s
  deadline fails with 124. A timely receipt precedes the final atomic finishing -> complete
  rename. Expiry competes for pending or finishing by renaming it to timeout.json; a final
  complete record is immutable. The worker requires the matching finite numeric receipt
  and terminal identity/state before summary/done, so timeout wins over provisional
  successful JSON. Missing/pending/finishing/conflicting records cannot authorize success,
  and final completion makes late timers inert. Receipt I/O and final publication have
  their own independent one-second termination backstop; this bounds completion after
  a timely staging observation without claiming an atomic filesystem+clock+exit operation.
  Never retain/message target Class objects or dlopen unloaded target images while
  enumerating metadata. This overrides the original constructor-time dump design after Yahel's
  discover 9.59.1 / iOS15.1.1 startup watchdog 0x8BADF00D report (UIScreen initialize wait).
  Under Dopamine the jailbreak's spawn hook honours
  DYLD_INSERT_LIBRARIES for root-spawned processes; also support the fallback of a RootHide tweak-style
  filter is NOT needed. Wait for launch <=30 s from injection entry, including main-queue
  scheduling and request preparation; injected metadata has a 300 s deadline, with generation
  stopping five seconds early for finalization. It checks 32-unit batches, yields after roughly
  5 ms of work and has an independent 300 s watchdog. hdump allows 335 s for runtime launch
  and export; FrontBoard submission has a separate 20 s budget and injected-job IPC allows
  355 s total while forwarding progress.json updates throughout.
  Local non-injected system exports retain the 30 s metadata watchdog.
- Header generator (shared): classes with superclass, adopted protocols, ivars (type decoding incl. structs, blocks,
  pointers, bitfields), properties with attributes (nonatomic, copy, weak, readonly, getter=, setter=),
  class/instance methods with decoded type encodings, categories where available, protocols (required/optional,
  properties), one .h per class/protocol plus <image>-Structs.h; skip Swift-only classes cleanly (name demangle via
  swift_demangle if available). Must never crash on odd encodings: be defensive.

## Mode 2: ipsw (static)
- Mach-O on disk: `ipsw class-dump <macho> --headers --output DIR` (check the real flags of the pinned ipsw version).
- Shared cache image: `ipsw class-dump <dsc path> <ImageName> --headers --output DIR`; dsc path
  /System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e (or /private/preboot/Cryptexes/OS/... on iOS 16).
- Encrypted on-disk images (including .appex) require experimental `--decrypt`, forwarded
  to the re-exec'd worker. Without it, fail with `<name> is encrypted. Re-run with
  --decrypt (experimental) or use --mode runtime.`
- Before staging an encrypted MH_EXECUTE, enumerate all processes with
  proc_listpids(PROC_ALL_PIDS) + proc_pidpath and compare realpaths. A match fails with
  `<name> is running; quit it (or reboot userspace) before --decrypt.`
- The root supervisor creates a root-owned 0700 staging tree at
  `<out>/.hdump-decrypted/.stage-<random>/<BundleDirName>/`, using the nearest enclosing
  .app/.appex directory name. Copy the executable under its original filename into a
  fresh file, and recursively copy that bundle's SC_Info directory beside it (regular
  files/directories only, no symlinks); fail clearly if the bundle or SC_Info is absent.
  Only this staged vnode may be mmap'd PROT_READ|PROT_EXEC for mremap_encrypted: never
  map the original executable, whose platform-main-binary association can panic PMAP_CS
  on RootHide/PPL. Always remove the entire staging tree, including on failure.
- Decrypted output copies live in <out>/.hdump-decrypted as mobile:mobile, mode 0644,
  with cryptid cleared, then the mobile worker runs ipsw. No target process is launched.

## App (HeaderDump.app)
UIKit Swift, MntKit Theme/NavyUI look (cards, glass, brand colour from the app icon — make a simple icon:
gradient + `{ }`-style glyph; pick brand colour from it; text contrast 4.5:1; body 17pt; 44pt targets; light+dark).
Chinese UI strings (zh-Hans) with English fallback.
- Tabs: 应用 / 系统框架 / 已导出 / 设置.
- 应用: searchable list of installed apps (icon, name, bundle id, version, 加密 badge); tap → detail with images list,
  mode picker (运行时 classdump / ipsw 静态), 导出 button, live progress parsed from hdump stderr.
- 系统框架: searchable list of shared-cache images and /System/Library/(Private)Frameworks; same export flow.
- 已导出: browse output dirs, view a .h with syntax-light colouring (non-monospaced body font per house rule),
  share as zip (UIActivityViewController), 在 Filza 中打开 (filza://view<real path>), delete.
- 设置: default mode, output dir, show CLI usage text.
- The app only calls `hdump` (posix_spawn, real path resolved with jbroot("/usr/bin/hdump")); no dumping logic in the app.

## Rules
- Do not run builds or device code; there is no Xcode here. Keep code compilable by reading carefully.
- No placeholders/TODO stubs in core paths.
