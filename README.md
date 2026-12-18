# HeaderDump

为 Dopamine RootHide（iOS 15–16、arm64e）开发的 Objective-C 头文件导出工具。一个 deb 包含 UIKit 中文应用 **HeaderDump.app**、命令行 **hdump**、运行时助手 **libhdumpruntime.dylib** 和固定版本的 **ipsw**。应用只调用 hdump，支持英文回退、浅色/深色、动态字体和系统分享。

**非官方声明：** HeaderDump 是 Doimty 维护的独立开源项目，与 Apple、Dopamine、RootHide、TrollStore、blacktop/ipsw 及被分析应用的作者没有隶属或官方合作关系，也不代表上述项目。第三方名称仅用于说明兼容性。HeaderDump 自有代码使用 [MIT 许可证](LICENSE)，第三方组件保留各自许可；导出的内容不属于本项目源码授权范围。

目前在 `feat/v0.1` 完善，已有 Codemagic deb 和真机问题反馈；当前提交的完整构建报告、产物对应及功能/UI 验收仍需补齐。验收状态见 [docs/VALIDATION.md](docs/VALIDATION.md)，变更与设备历史见 [docs/DEVLOG.md](docs/DEVLOG.md)。

## 安装与界面

适用已越狱的 Dopamine RootHide iOS 15–16 设备。软件包架构为 `iphoneos-arm64e`，不是普通 IPA；TrollStore 单独安装无法提供所需的 RootHide 环境和 setuid CLI。使用包管理器安装 Codemagic 的 `com.doimty.headerdump_0.1.0_iphoneos-arm64e.deb`，或在设备的 root 终端运行：

```sh
dpkg -i /path/to/com.doimty.headerdump_0.1.0_iphoneos-arm64e.deb
```

安装脚本设置 CLI 权限并调用 `uicache` 注册应用。找不到图标时先确认软件包安装成功和设备上的 `uicache` 可用。`hdump version` 应输出 `hdump 0.1.0`。

- **应用**：搜索名称或 bundle ID，查看版本、加密标记和主程序/Framework/扩展映像；选择全部或单个映像、模式，再导出。
- **系统框架**：搜索共享缓存和磁盘上的系统框架、动态库；使用与命令行相同的镜像目录。
- **已导出**：浏览目录、预览 `.h`、分享 ZIP、在 Filza 中打开和删除。预览使用系统比例字体与轻量语法着色。导出失败后保留已有文件；运行中的任务不能分享或删除。后台删除文件夹期间，重叠的新导出和分享会提示等待；目录归档完成后也会再次检查源目录是否仍在删除。
- **设置**：默认模式、mobile 可写的绝对输出路径与 CLI 用法。应用每次导出新建独立子目录，并记住之前的输出位置。

导出时显示实时进度，可“停止导出”。如果出现元数据限制或部分扩展无法启动，结果会显示“导出完成，含警告”及具体原因。请查看 `summary.json` 中各映像的 `warnings` 和顶层 `skipped`（若有），确认所需映像已导出；元数据警告本身不表示跳过了映像。运行时会启动或重新启动目标应用并结束该次进程，请先保存目标应用中的工作。

## 两种导出模式

| 模式 | 输入与行为 | 限制 |
| --- | --- | --- |
| 运行时 classdump | 在进程内读取 ObjC 元数据；系统镜像在 hdump worker 内 dlopen，应用通过助手注入读取 | 可读取加密 App 的已加载元数据；依赖 jailbreak 注入和目标初始化，部分应用/扩展可能启动失败 |
| ipsw 静态 | `ipsw class-dump --headers --output` 读取 Mach-O 或 dyld shared cache | 默认拒绝 `cryptid != 0`；可选的实验性 `--decrypt` 见下文；纯 Swift 镜像可能没有 ObjC 头文件 |

运行时模式生成类、父类、协议、ivar、属性、类/实例方法及 `<image>-Structs.h`。Swift-only 类跳过并记录；category 名称仅在实现符号可恢复时保留，否则使用恢复分组。runtime 本身不提供 block/函数完整签名或已经剥离的 category 信息，头文件中会保留注释/警告。Apple libobjc 的公开 API 不返回协议 optional 属性表；可取得的 getter/setter 会作为 `@optional` 方法保留，无法据此还原属性的全部修饰符。私有父类或外部 category 的声明仍需相应依赖头文件。

应用注入入口只登记任务，等应用启动完成通知返回主队列、最外层主 run loop 首次空闲后，才在独立后台队列读取已加载映像；启动回调中的嵌套循环不会提前放行，扩展只需等待同一空闲边界。生成器用不持有对象的类指针，避免读取元数据时触发目标 `+initialize`，每 32 个元数据单元检查分片、累计约 5ms 后让出后台线程。尚未加载的框架会明确报错，建议选择已经加载的单一映像或使用 ipsw。导出过程会实际启动并在结束时终止目标应用，请先保存应用内工作。此调整针对小红书 discover 9.59.1 在 iOS15.1.1 上的启动 watchdog 崩溃；对应新 deb 与设备复验仍待完成。

category 属性被 runtime 合并进主类时，其已有 getter 声明与属性一起保留在主接口，category 来源写入注释。返回 `Class` 的实例 `init…` 方法需要 ARC method family 回退；导出声明附带 `objc_method_family(none)`、原因注释和警告。这类属性只有 `@dynamic` 元数据、没有 getter 方法条目时，会依据属性补出必要的 getter 声明。协议仅有属性、缺少 getter 方法描述时也作同样回退，并保留 required/optional 范围；原始 method family 属性无法从 runtime 恢复。

对象属性的 setter 方法编码通常只剩 `id`，属性本身仍可能保留 `NSString *` 等类型。有效的可写对象属性会声明自己的 setter，导出头避免重复输出类型冲突的独立方法。协议 setter 的 required/optional 状态与属性不同时，保留该方法原来的约束和类/实例范围，参数从属性恢复并记录说明与警告；被省略或只读的属性不影响独立方法保留。

聚合类型使用显式的 `struct HD_…`／`union HDUnion_…` 声明，指针、数组和 atomic 中也使用相同写法；公共头不再为这些 tag 增加同名 typedef。这样可同时保留名为 `HD_…` 的真实 ObjC 类及其对象属性，避免生成器自造的别名与类名冲突。聚合布局和原始类名继续保留。

多层数组除了逐维数量限制，还会在可确定的最小字节数已经超过 Clang 声明上限时，将超限那层回退为带注释的 `void *` 并记录警告，保留外围指针或数组层级。此检查不推测聚合的填充、位域和未知布局，不能代替完整的头文件编译验证。

运行时导出遇到仅大小写不同的头文件名时，会为冲突文件使用稳定摘要名称，并同步更新父类／协议的本地导入和 `summary.json` 清单。这样在不区分大小写的磁盘上也能保留每份声明；头文件内的类名与协议名不变，具体映射会写入警告。

生成的公共类型头只导入 Objective-C 基础类型，按需导入外部 `NSObject`／`NSProxy` 父类头，避免导出 Foundation 自身时由 umbrella 头提前定义同名类。阅读 SDK 类的导出声明时，请单独导入该组生成文件；与 SDK 中已经定义的同名类一起导入仍会造成接口重定义。

元数据名称若与已知的头文件宏或 Clang 上下文宏（如 `__LINE__`、`__FILE__`、`__COUNTER__`）完全相同，会在无法直接声明的位置省略并记录原因，避免预处理器将名称展开成数字或字符串。宏名对象类型回退为 `id` 并保留有效协议；宏名自定义 getter/setter 回退为普通访问器。聚合字段已有编号后缀、tag 已有前缀时仍保留原名称信息。

`id *`、`NSObject **` 等指向对象存储的指针，其 ARC ownership 不在 runtime 编码中。导出为显式 `__unsafe_unretained` 并附注释与警告，便于 ARC 下声明和阅读；该限定是回退值，不能据此认定原始源码采用相同的内存管理语义。

union 内的对象成员也不保留 ownership。为使 union 及其按值参数/返回值可在 ARC 下声明，导出头对 union 及其按值包含的数组、struct 中的对象成员使用同样的注释回退；普通指针指向的独立 struct 不随之改变。该处理保留编码中的类型布局，不能恢复原始内存管理方式。

## 命令行

在 NewTerm 或 SSH 的 mobile/root 会话运行：

```text
hdump list apps [--json]
hdump list system [--json]
hdump list images <bundle-id|path> [--json]
hdump dump --mode runtime|ipsw <target> [-o DIR] [--image NAME] [--zip] [--decrypt]
hdump version
```

`target` 可为 bundle ID、`.app` 路径、Mach-O 路径、framework 路径或共享缓存镜像名称。`--image` 接受唯一镜像名或完整路径；重名请使用 `list` 返回的完整路径。

列表无法读取或验证某个磁盘可执行文件时，加密状态显示为“加密状态未知”（文本列为 `unknown`，JSON 的 `encrypted` 及映像 `cryptid` 为 `null`），不会标成未加密；只有 install name 的系统框架和缓存映像仍保留在目录中，此时未知指磁盘文件的 cryptid 无法取得。实际导出仍重新检查输入，未知状态不会启用实验性解密。

列表扫描会跳过深层不可读、已消失或超过递归深度的子树，并跳过映像目录中的本地化与签名资源；列表中的磁盘部分可能因此省略这些子树。顶层目录损坏、映像数量超限和无效主程序仍会明确报错。实际导出会重新解析并验证所选输入。

```sh
# 列出安装应用、系统镜像与应用内映像
hdump list apps --json
hdump list system --json
hdump list images com.example.app --json

# 应用运行时导出，加密 App 优先选择此模式
hdump dump --mode runtime com.example.app --zip

# 只导出应用中的某个 Framework
hdump dump --mode runtime com.example.app --image ExampleFramework -o /var/mobile/Documents/HeaderDump/ExampleFramework-runtime

# 静态导出共享缓存中的 UIKitCore
hdump dump --mode ipsw UIKitCore -o /var/mobile/Documents/HeaderDump/UIKitCore-ipsw --zip

# 静态导出已解密或未加密的磁盘 Mach-O
hdump dump --mode ipsw /path/to/Example.app/Example -o /var/mobile/Documents/HeaderDump/Example-ipsw
```

默认输出为真实文件系统的 `/var/mobile/Documents/HeaderDump/<名称>-<模式>/`，不在 jbroot 内。自动名称以 `.` 开头时会加 `_` 前缀，使目录和同级 ZIP 能在“已导出”页显示；显式 `-o` 路径由用户指定。目录必须为空且归 mobile:mobile；重复导出请使用新的 `-o`。文件由 mobile 写入，`--zip` 在输出目录旁生成同名 `.zip`，不会覆盖已有压缩包。目录名超过 210 个 UTF-8 字节时，ZIP 文件名使用完整字符前缀与原名的 SHA-256，为临时文件后缀预留空间；压缩包内部仍保留完整目录名，实际压缩包路径见 `ARCHIVE` 行。

stdout 用于列表 JSON/文本或版本。stderr 协议如下：

```text
PROGRESS 0/2 Example
PROGRESS 2/2 Framework
WARN skipped extension …
ARCHIVE /var/mobile/Documents/HeaderDump/Example-runtime.zip
OK /var/mobile/Documents/HeaderDump/Example-runtime
```

失败返回 `ERR 信息` 和非零退出码；常见码为 64（参数）、65（输入/元数据）、69（助手或加载失败）、73/74（目录/I/O）、77（权限）、124（超时）、128+信号（中断）。系统错误也可能保留其具体退出码。

文本或 JSON 列表接入 `head` 等提前关闭的管道时，`EPIPE` 安静退出 0；其他写入失败仍报错。列表收到 SIGINT/SIGTERM 时，枚举调用返回后、逐项准备/输出及最终收尾都会检查中断，返回 130/143 和 `ERR List interrupted.`，同时发生的管道关闭不会覆盖该状态。版本、帮助和导出完成状态的写入失败保持非零退出。

CLI 安装为 root:wheel、4755，仅允许 root/mobile 调用。root supervisor 管理启动和必要的实验性解密；输出 worker 永久降到 mobile:mobile 后生成文件、运行 ipsw 和收集容器结果，避免以 root 写任意导出路径。本地运行时元数据窗口为 30 秒；注入进程从入口起等待启动最多 30 秒，主队列排队和后台请求准备也计入该期限，后台元数据有 20 秒协作预算和 25 秒独立超时，CLI 在 60 秒后兜底回收（FrontBoard 另有提交等待，worker IPC 上限 100 秒）。超时为 124，已有输出保留。ipsw 每镜像最多 300 秒，元数据完成后的 summary/ZIP 收尾另有 300 秒限制。

注入会话的 `summary.json`、`done.json` 还需通过终态校验：运行时先暂存收尾，记录重命名返回后的时钟，再与 watchdog 原子争用最终记录。时钟已经到达 25 秒期限或超时先获胜时返回 124，即使目录中留有成功摘要；缺少时间确认、仍在暂存中也不能作为成功。时间确认与最终发布另有独立一秒退出兜底，防止写盘停滞，不能据此将文件操作和进程退出视为一个原子动作。最终提交后，迟到的 watchdog 不再改写结果。CLI 与运行时应使用同一 deb 中的版本；旧会话不能作为成功输出。此协议及原启动 watchdog 修复仍待对应构建和真机复验。

## 运行时回退与实验性解密

默认 `--launcher auto` 先尝试挂起启动；直接启动失败时对 App 使用 FrontBoard 回退。排查时可指定 `--launcher spawn` 或 `--launcher fbs`。FrontBoard 路径使用 bundle 专属、120 秒过期的临时请求和 tweak-loader 过滤器，同时尝试经调试环境传入 `DYLD_INSERT_LIBRARIES`；服务不提供有效 client port 时使用无端口启动 API。目标在自身容器 tmp 中导出，由 mobile worker 收集。supervisor 在成功、失败、超时或中断后清理请求与临时 tweak。环境是否被服务保留及越狱注入开关的影响仍需设备验证；未发现运行时输出时，错误会指出运行时可能未加载，并提示检查注入或改用 ipsw。

**`--decrypt` 是 CLI 的显式实验选项，界面默认不启用。** 此前直接映射原主程序曾在 iOS 15.1.1 RootHide/PPL 上触发 PMAP_CS 内核 panic；当前缓解尚待真机验证。优先使用运行时模式。若自行测试静态解密，先退出目标应用及扩展：

```sh
hdump dump --mode ipsw com.example.app --decrypt -o /var/mobile/Documents/HeaderDump/Example-decrypt-test
```

仍在运行的主程序会被拒绝；可退出或重启 userspace 后重试。解密要求最近的 `.app`/`.appex` bundle 含 `SC_Info`。supervisor 把原文件名和 SC_Info 复制到新建、root 0700 的暂存 bundle，只映射暂存 vnode；拒绝符号链接及特殊文件，并在完成/失败后删除暂存树。解密副本保存在输出的 `.hdump-decrypted`，归 mobile:mobile、0644，清除所选 slice 的 cryptid。详细约束见 [docs/IPSW.md](docs/IPSW.md)。

## Codemagic 与源码构建

工作流 **`headerdump-roothide`** 使用 `mac_mini_m2`、Xcode **16.4**、Apple clang/swiftc 及 Homebrew `ldid dpkg go`，不依赖 Theos。`feat/v0.1` 和 main 的 push 可触发构建，前提是 Codemagic 项目和仓库 webhook 已连接；也可在 Codemagic 手动选择此分支与 workflow。

流程依次获取固定 RootHide 依赖、运行 Mac 主机上的类型解码/Mach-O/ZIP/头文件生成/supervisor/FrontBoard 假服务/解密权限边界/启动调度/注入收尾/JSON 十类回归检查、交叉编译固定 `blacktop/ipsw v3.1.600`、构建 app/CLI/runtime 并打包。FrontBoard 假服务覆盖真实启动函数的失败收尾；解密权限检查抽取生产 helper 并模拟进程边界，不调用 ptrace、fork 或加密映射；注入收尾检查直接抽取生产 finalizer 和请求执行函数，覆盖成功、普通失败、超时与标记写入失败的退出状态，以及准备/启动放行时达到或超过 30 秒的拒绝边界。这些检查不启动 iOS 应用或执行注入 constructor。`out/host-checks.txt` 归档对应源码 SHA、Mac clang 版本和回归输出，失败仍保留日志。helper 同时固定 commit，并应用精确架构匹配、iOS framework 路径、SDK 隔离和头文件写入错误传播四处补丁，随包记录来源。arm64e ObjC 使用 `-fno-ptrauth-objc-class-ro`，Swift importer 传入相同选项。CLI/app/runtime 带 arm64 + arm64e；Go helper 为 iOS arm64。

产物为 `out/com.doimty.headerdump_0.1.0_iphoneos-arm64e.deb`。**Check package** 拆分每个架构检查签名权限、RootHide 链接、iOS 平台/最低版本、包信息与资源，不执行 iOS 二进制；包内 `usr/share/doc/com.doimty.headerdump/build-info.json` 记录源码 commit、工作区状态及工具版本，CI 要求与当前干净提交一致。ipsw 的 `UPSTREAM` 另带本地构建脚本、补丁与签名输入的 SHA-256 指纹，缓存复用和包检查都要求与当前源码一致。`out/package-check.json` 保存这些来源信息、逐架构结果和 deb SHA-256。CI 通过不能替代安装、注入、导出内容及 UI 真机验收。

macOS 上的构建参数和 ipsw PATH 回退见 [docs/IPSW.md](docs/IPSW.md)。`BUNDLE_IPSW=0` 仅用于明确缺少 bundled helper 的构建：设备需自装兼容的 **iOS ipsw**，并让它位于 hdump 的绝对 PATH 目录（图形应用的 PATH 可能与终端不同）。正式 workflow 要求 helper 构建成功，不自动省略。

实现规格：[docs/SPEC.md](docs/SPEC.md)；模块说明：[CLI](impl/cli/README.md)、[App](impl/app/README.md)；构建入口：[impl/scripts/package-local.sh](impl/scripts/package-local.sh)。反馈问题时请附提交号、iOS/RootHide 版本、完整命令或界面操作、stderr 和对应 `summary.json`。
