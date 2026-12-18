# ipsw 静态导出与打包

HeaderDump 使用 blacktop/ipsw 生成磁盘 Mach-O 和 dyld shared cache 的 Objective-C
头文件。静态模式无需启动目标应用；App Store 加密主程序及 `.appex` 默认报错：
`<name> is encrypted. Re-run with --decrypt (experimental) or use --mode runtime.`
显式指定 `hdump dump --mode ipsw <target> --decrypt` 才由 root supervisor 尝试实验性
FairPlay 解密；需安装 setuid root 的 hdump。加密应用也可使用 `--mode runtime`。

使用 `--decrypt` 会启动一个新的挂起进程并在结束时终止它。若源文件是 `.app` 的主程序，
supervisor 通过 `HDLaunchApplicationSuspended` 交由 FrontBoard 启动（先结束旧实例）；其他程序，
包括 `.appex`，由 `posix_spawn` 的 `POSIX_SPAWN_START_SUSPENDED` 启动。源文件不必依赖暂存 bundle
或 `SC_Info`。supervisor 使用 `task_for_pid` 获取任务，遍历 VM region/submap，并以 Mach-O
架构和 `LC_UUID` 匹配映像；最多等待 15 秒，每 50 ms 重试并检查取消。

解析所选 arm64/arm64e slice 的 `LC_ENCRYPTION_INFO(_64)`、`LC_UUID` 和段表后，按文件偏移定位
加密段，并从挂起任务以最多 1 MiB 的块读取明文。输出先复制原文件，再写入明文、将 `cryptid`
清零并 `fsync`；最终副本保存到 `.hdump-decrypted/`（mobile:mobile、0644），再交给 mobile worker
调用 ipsw。清晰的 `cryptid=0` 输入只复制。所有成功和失败路径都会终止目标进程、释放 task
端口；由 `posix_spawn` 启动的进程还会被 `waitpid` 回收，失败时删除不完整输出。旧的直接可执行
映射曾在 iOS 15.1.1 Dopamine RootHide/PPL 触发 PMAP_CS 内核 panic；新路径不执行可执行映射，
但 task 权限和设备行为仍需对应新 deb 上机验证，详见 `DEVLOG.md`。

## 固定版本与编译

源码固定为 `https://github.com/blacktop/ipsw.git` 的发布标签 **v3.1.600**，不跟随
默认分支，同时核对 commit `e05f48de3c182ac51c37c738d63c195f949aafaf`。
`impl/third_party/ipsw/build-ipsw.sh` 浅克隆该标签，检查 `class-dump`
命令仍注册 `--headers` 和 `--output`，然后编译 `./cmd/ipsw`。构建产物为
`impl/third_party/ipsw/build/ipsw`；同目录保存上游 LICENSE、标签和实际 commit，
打包时一起保存在 `/usr/share/doc/com.doimty.headerdump/`。
`patch-source.py` 应用四处显式补丁并在 UPSTREAM 记录：`class-dump --arch` 改为
精确匹配，防止 `arm64` 子串先命中 `arm64e`；ApplePushService 的 load path 改为
iOS 平坦 framework；dyld split 的 cgo CFLAGS 移除硬编码 macOS SDK include，统一使用
wrapper 指定的 iPhoneOS sysroot；ObjC 头文件写入的普通 I/O 错误从上游的静默成功改为
返回错误，避免部分文件已生成时仍接受残缺导出。超过 255 UTF-8 字节的头文件名，在写入、
umbrella 和本地 import 中统一映射为完整字符前缀（最多 160 字节）加原始叶名的完整 SHA-256
及 `.h`，最长 227 字节；普通名称保留。这样长名称不会只取相同前 50 字节而互相覆盖，引用也
不会继续指向不存在的原名。完整父路径过长等写失败仍返回具体错误。上下文不匹配则构建失败，不能静默漏补丁。

应用补丁后，CI 从真实上游源码抽取 `headerFileName`、`writeHeader` 和它们的结构定义，仅替换
日志入口，用 Go 标准库运行 `header-names_test.go`：检查普通/边界/长中文和 emoji 名称、同前缀
长名、映射幂等性、真实文件与 local/import 引用一致、既有短文件保留及写失败；另断言三处
umbrella 清单添加都经过同一映射。测试使用主机 GOOS/GOARCH、关闭 cgo，不运行 iOS 程序。
本机只复核文本补丁、抽取、Python 与 shell 语法；该 Go 回归尚未编译或执行。

在带 iPhoneOS SDK 的 macOS/Xcode 环境中执行（CI 使用 Xcode 16.4）：

```sh
brew install ldid dpkg go
export CC="$(xcrun --sdk iphoneos -f clang)"
export SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
export SWIFTC="$(xcrun --sdk iphoneos -f swiftc)"
export LIPO="$(xcrun -f lipo)" LDID=ldid
export ROOTHIDE_INC=/tmp/rhh
export ROOTHIDE_LIB=/tmp/rhl/iphone/roothide
export ARCHS="arm64 arm64e"
make -C impl ipsw
make -C impl package
```

RootHide 的头文件和库使用 `codemagic.yaml` 中的固定 commit。`ROOTHIDE_INC`
必须含 `roothide.h`，`ROOTHIDE_LIB` 必须含 `libroothide.tbd` 或对应 dylib。
CLI、运行时 dylib 和 Swift app 使用同一 SDK；arm64e 的 ObjC 编译必须传
`-fno-ptrauth-objc-class-ro`，Swift app 的 clang importer 使用
`-Xcc -fno-ptrauth-objc-class-ro`。app 的独立 Makefile 必须接收这些环境变量，
并输出 `impl/app/build/HeaderDump.app/{Info.plist,HeaderDump}`；签名文件为
`impl/app/HeaderDump.entitlements`。正式打包先单独执行 `make -C impl/app clean`，再构建 app，
使环境参数变化或已删除的资源不被旧 `.signed`/bundle 内容遮盖；独立 app Makefile 仍可增量开发。

ipsw 的关键构建参数：

- `GOOS=ios GOARCH=arm64 CGO_ENABLED=1`：真正的 iOS 设备可执行文件；Go 没有
  `arm64e` 架构，此 helper 只带 arm64，可由 arm64e 设备运行。
- `CC` 默认来自 `xcrun --sdk iphoneos -f clang`；临时 wrapper 给 cgo 和外部
  链接器统一传 `-target arm64-apple-ios15.0 -isysroot "$SDK" -fblocks`，并设置 `SDKROOT`。
  `-fblocks` 覆盖上游 dyld cgo 中的 C block literal，不混入 Mac SDK 头文件。
- `-trimpath -buildmode=exe -ldflags='-s -w -linkmode=external'`：移除构建路径、
  Go 符号/调试信息，并使用 iOS cgo 所需的外部链接器。`GOOS=ios` 自动启用
  ios/darwin 约束，不添加未经确认的功能标签。
- Apple `strip -S -x` 在签名前执行；随后 `ldid -Sipsw.entitlements` 写入
  platform-application、no-sandbox、container-required=false，以及 RootHide 读取
  应用文件所需的 AppBundles/AppDataContainers 存储权限，与 app/CLI/runtime 一致。
  四个组件的存储权限均由 Check package 逐 slice 检查。权限要求来源为
  [RootHide 开发文档](https://github.com/roothide/Developer/blob/main/entitlements.md)。

打包默认要求成功构建 helper，不会把 macOS 的 Homebrew ipsw 放进 deb，也不会
执行交叉编译产物。完整 deb 输出到仓库根目录 `out/`；脚本 stdout 只有 deb
的绝对路径，构建日志发往 stderr。

`build-inputs.py` 为本地 helper 构建脚本、补丁、头文件名主机回归、签名权限及指纹算法自身生成
`Inputs-SHA256`，构建时写入 `UPSTREAM` 并随包保存。打包复用 `build/ipsw` 前检查这个
指纹；记录缺失或输入已变时重新构建，避免同名补丁更新后继续打包旧 helper。
`Check package` 也与当前源码核对相同指纹，补丁名称相同不能替代内容一致性。

## 调用协议

磁盘 Mach-O：

```sh
ipsw class-dump /path/to/MachO --headers --output /var/mobile/Documents/HeaderDump/MachO-ipsw
```

即 `ipsw class-dump <macho> --headers --output DIR`。CLI 还传入 `--arch arm64e|arm64|v8`，
确保 fat/universal 文件使用与解密一致的设备兼容 slice。共享缓存形式增加第二个
位置参数（镜像名称）：

```sh
ipsw class-dump /System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e /System/Library/PrivateFrameworks/UIKitCore.framework/UIKitCore --headers --output /var/mobile/Documents/HeaderDump/UIKitCore-ipsw
```

即 `ipsw class-dump <dsc path> <ImageName> --headers --output DIR`。
镜像参数使用 CLI 已解析的完整 install path，避免重名 basename 使上游进入交互式选择。
已复核 v3.1.600 的 `pkg/dyld/file.go` 中 `File.Image` 同时支持路径和 basename。
子进程返回 0 后，worker 仍会遍历输出核对归属和普通文件，要求至少一个非空可读 `.h`；
空文件、链接/特殊文件或目录枚举失败不能报告成功。iOS 16 的缓存
也可能位于 `/private/preboot/Cryptexes/OS/` 下；CLI 按既定五个系统/Cryptex候选依次寻找，
只接受在当前CLI凭据下能以只读方式打开的普通文件。目录、特殊文件、不可读路径和悬空链接
不会遮住后面的候选，非阻塞打开避免无writer的FIFO卡住；指向普通文件的兼容链接仍可用，
返回规范路径。全部不可用时报ERR/66；这一步不验证缓存格式，也不证明后续mobile helper
拥有相同读取权限，实际解析和访问错误仍由ipsw返回。升级固定
标签时，应同时复核上游命令对这两种位置参数的处理，并在设备上验证生成 `.h`。
构建脚本的源码检查只能验证旗标注册，不能代替设备验证。

## PATH 回退

默认 helper 安装在 `jbroot:/usr/libexec/hdump/ipsw`。现有 CLI 优先使用它；
缺失或不可执行时，在调用者的 `PATH` 中寻找可执行的 `ipsw`，忽略相对路径。
候选必须解析为普通可执行文件；可搜索目录及特殊文件不会遮住后续 PATH 条目，指向普通程序的链接可用。
这一步和静态导出在降权到 mobile 后进行。没有找到时会返回明确错误。
PATH helper 也应提供等价的精确架构匹配；原版 v3.1.600 的 `arm64` 子串匹配不能
保证在混合 fat 文件中选择正确 slice，建议使用本项目构建的 helper。

cgo/iOS 构建仍依赖上游及其依赖项对 iOS 的支持；缺少 Apple SDK、依赖只支持
macOS 或链接 iOS 不提供的系统库都会使交叉编译失败。本次只编写打包文件，
没有运行构建或设备代码，尚不能确认固定版本的完整依赖链能在 iOS 上编译。
如果构建失败，应保留错误日志并使用显式回退：

```sh
BUNDLE_IPSW=0 make -C impl package
```

这样 deb 只省略 bundled ipsw，设备上需另行安装兼容上述命令形式的 **iOS** ipsw，
并保证它在启动 hdump 时的 `PATH` 中。app 启动时的 PATH 可能与终端不同，优先
将用户安装的 helper 放在 jbroot 的 `/usr/bin`。CI 的正式工作流始终打包 helper，
不会自动跳过失败。

`hdump` 由 postinst 先 `chown root:wheel` 再 `chmod 4755`，用于现有运行时模式的
root supervisor；静态 helper 不是 setuid。postinst 同时用 `uicache -p` 注册 app。
