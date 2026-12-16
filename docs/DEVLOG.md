# DEVLOG
## 接续检查点（2026-12-16，保持 active）
- 分支为 `feat/v0.1`，原有实现基线 `15f9885`；最新功能提交 `92b0dff` 已使用 deploy key 非 force 推送，工作区在本检查点之前干净。`main` 未合并；不得因原 goal 文本写 push main 而忽略 Yahel 后续更正。换机后已 fetch 核对，watch 23:17 提到的五份取消处理修改完整保存在 `bc173fb`，且为本地/远端分支祖先，没有丢弃。
- 本批提交：`6cd57a9` 本地 runtime watchdog、`c895bbc` 分享/预览边界、`9909cc2` 聚合依赖、`60b916b` manifest、`3653972` IPC、`ee74f18` FBS 锁、`3ecb091` Mach-O fixture、`eceff35` 注入计划 digest；随后 `8a085ee` ZIP 取消/fixture、`bc173fb` FBS/解密取消、`67ee9c1` 扩展失败分类、`c65c074` UIKit 列表/辅助功能、`0d4b9a7` 协议依赖/generator fixture、`4b57a2c` ipsw 完整路径/结果校验、`eae2850` 固定 commit/精确架构补丁。
- 后续已推送：`b663763` 后台有界预览、`c457edc` 独立收尾期限、`dc32d88` summary/JSON 边界、`1c1a8ab` 系统图标/非阻塞路径、`40129dd` deb 来源和部署版本、`91a95e5` root-owned FrontBoard 请求、`92b0dff` ipsw SDK 隔离；各模块细节在下面持续记录。
- 本机在 `92b0dff` 核对 diff、所有 shell/内嵌 workflow 脚本语法、YAML、Python AST、plist/entitlements、71 个中英文 UI 键一致及文档编码。固定 ipsw 三处 source patch 在新建临时目录使用原始 commit 文本逐项核对，只改动预期内容；临时资料不属于交付，代码和规则均已入库。没有编译、运行 Mac 回归或设备代码。
- 验收门槛仍未通过：没有对应新提交的 Codemagic build ID、deb、SHA-256、package-check.json 或设备截图/结果。工具检索无 Codemagic/Secure Vault 接口，按 MATERIALS 仍由 supervising agent 触发。推送与 YAML 不能替代构建成功证据；后续取得真实日志后修复失败步骤，保持验收表事实准确。
- 后续审阅：类型声明在位域指针/opaque 值等异常元数据下的有效性、Mac fixture 的编译与语义、iOS cgo 依赖链；收到 CI 日志后优先修实际失败。预览/收尾/summary 的旧审阅项已有上列提交，不能重复当成未实现项。新请求位置在 sandbox 中的读取、可选 UIKit 图标 API 和注入行为待设备；保持 UIKit/中文/无 SwiftUI/无等宽字体，保留历史 PMAP_CS 风险事实。

## 持续完善（2026-12-16）
- 用户明确要求恢复持续工作；系统与 goal 工具现已确认 active，继续既有目标，不另建或缩小目标。
- CLI：系统目录短名称解析后重新检查磁盘 Mach-O，避免 ipsw 把磁盘专属 dylib 误作共享缓存输入。为本地系统镜像 runtime worker 增加 supervisor 的 30 秒 watchdog，并让 worker 独立进程组；先 SIGTERM、一秒后杀进程组，超时返回 124。修正 IPC 关闭后 busy loop/无期限 wait 路径。复核调用签名和进程创建错误处理，通过 diff 检查；未运行构建或设备代码。
- UIKit 文件交互：活动输出路径按真实路径比较，所有分享入口（含直接点 ZIP 和预览页按钮）统一检查，菜单同步禁用；归档结果返回时再次检查，失败时清理临时分享目录，拒绝特殊文件/符号链接。历史输出根路径和重复目录去重；预览通过 FileHandle 最多读取 8 MiB + 1，避免大小检查后文件增长造成无界读取。新增中英提示，静态检查通过，界面/分享仍待设备验收。
- runtime 结构体定义：保留字段类型模型，按值依赖生成聚合定义，使“先出现不完整类型、稍后得到布局”的嵌套结构体可以正确声明。指针只需前向声明；非法按值递归、缺失布局和过深依赖改为带原因的 void * 并加入 summary 警告。只有 qualifier 的截断编码也会告警。扩展 Mac CI 用例覆盖延迟定义、opaque 值、循环值和正常指针递归；本机仅源码/语法复核，未执行回归程序。
- runtime 完成协议：每镜像 summary 记录原请求路径和 .h 文件清单；worker 在接受注入结果前核对顺序/身份、数量、唯一安全文件名、实际普通文件及 mobile:mobile 归属，缺失/空文件返回 ERR。元数据警告以有界 WARN 进入 UI（完整内容保留 summary）；类和协议头文件显式导入 adopted/parent protocol 文件。dlopen 的临时 assertion handler 以 finally 恢复。静态审查完成，注入与头文件语义仍待 CI/设备验证。
- CLI IPC：poll 后的消息收发改为有超时的非阻塞传输，防止部分请求/响应无限等待；验证 worker fd=3、已连接 Unix stream 与 UUID seed。worker 设置 CLOEXEC，supervisor 将 socket 源 fd 移到 4 以上再 dup2，避免 stdio 关闭导致 fd 冲突；内存分配失败明确退出并关闭通道。源码/调用链复核与 diff 通过；未运行构建或设备代码。
- FrontBoard 并发：在 root 拥有的已安装 runtime 目录以 0600 普通文件 + flock 排他锁保护共享请求/tweak，第二个回退直接返回 75 和重试提示，不清理他人的任务。锁 inode 保留，进程退出自动释放；清理只处理指定 dylib/plist 与请求 JSON，RootHide 路径不可解析时明确报错。源码复核/diff 通过，跨终端并发仍需设备验证。
- Mach-O 校验：读取仅接受普通文件且非阻塞，完整 64-bit header 限在 slice 内；fat table/offset/大小与 header subtype 一致，薄文件也验证设备兼容性；拒绝重复/32-bit encryption command、加密范围越界或重叠 load commands。Mac CI 加入实际 production inspector + 合成磁盘文件回归，覆盖 arm64e/arm64 选择、cryptid、截断、table 重叠、重复命令、FIFO 等。本机检查脚本/YAML 与源码，不运行编译或用例。
- 注入计划一致性：顶层 dylib 与递归目录排序，实际循环和添加入口均约束数量；worker 的每条注入请求带 canonical job JSON 的 SHA-256，supervisor 与启动前预计算计划比较后才执行。应用更新/枚举变化时明确报错，不会对错误索引启动目标。源码/diff 检查完成，CommonCrypto 与实际 re-exec 协议仍待 CI/设备验证。
- ZIP：用流式 URL 枚举代替 allObjects，捕获目录枚举错误；普通文件以非阻塞方式打开并复核 inode，逐文件/读取块及最终发布前检查取消，空目录也覆盖。停止时删除临时 ZIP、返回 143，头文件保留；4 GiB 限制包含结尾记录。新增 Mac CI production writer 回归（中文/嵌套/空/多块文件、拒绝 symlink/FIFO、取消清理、防覆盖），用 Python zipfile 独立检查名称、CRC 和字节。仅源码/diff、脚本/Python 静态检查，未执行编译或回归程序。
- 取消路径：FrontBoard 单次 20 秒 semaphore 等待改为 100 ms 轮询取消，旧进程/PID 等待也检查；超时/取消保留已观察到的新 PID 交 finally 清理，迟到 callback 不在锁释放后终止进程，避免杀掉后续任务。尚无已验证 API 撤回服务中已提交的启动。实验性解密在进程枚举、SC_Info、每 64 KiB 复制/写入、执行映射及解密前检查取消，走 finally 删除 staging 和不完整副本，返回 143；不能中断已经进入的内核调用。静态模式准备逐镜像检查取消。仅源码和 diff 检查，FrontBoard/内核清理仍需设备验收。
- 扩展失败语义：supervisor reply 显式标记“扩展启动受限”，仅 RootHide rc=202、权限/格式/平台拒绝或 FrontBoard 不支持 appex 可以 WARN/skipped；计划摘要、IPC、超时/信号、收集和 manifest 错误保持 fatal。修复原来所有小于 128 的 appex 错误都被吞成部分成功的问题，worker 同步校验 reply 状态/flag。源码调用链与 diff 检查完成，未执行设备代码。
- UIKit 列表：共享可复用 HouseCell，重置 accessory/禁用/辅助状态并用图标请求身份避免复用串图；图标加载合并同项进行中的请求，按版本缓存并限制图片内存，缺失结果缓存。badge 高度按文本自适应，辅助功能大字体改为详情内换行；动态字号变化刷新行配置，模式/镜像选中带 VoiceOver selected trait。仅 Swift/UIKit API 源码与 diff 检查，滚动/大字体/VoiceOver 待真机。
- runtime 协议依赖：需要的协议生成异常或遍历超限明确返回 ERR，发布前核对每个 parent import 有文件，避免原先警告后仍成功产出缺失引用。协议总数加上限。新增 Mac CI production generator fixture：真实 ObjC 类/继承/协议/required/optional/属性/ivar/方法/外部 category，核对 manifest 后用 clang 检查生成头文件；Mac fixture 替换 UID/GID 查询与输出目录边界 helper，deb 无旁路，元数据和头文件生成使用原实现。仅源码与脚本静态检查，回归未执行。复核后确认类名不含连字符，不存在与 `<image>-Structs.h` 的名称碰撞。
- ipsw 路由/结果：读取固定 v3.1.600 源码（tag 当前指向 `e05f48de3c182ac51c37c738d63c195f949aafaf`），确认 `File.Image` 支持完整 install path，CLI 不再截 basename，避免重名后进入交互式选择。退出 0 后完整遍历 mobile 输出，拒绝 symlink/特殊文件/归属错误/枚举错误，逐个 .h 以非阻塞 O_NOFOLLOW 打开核对 inode/非空，至少一个头文件才成功；逐镜像/扫描时响应取消。仅源码/diff，未执行构建或 helper。
- ipsw fat 架构：上游 `--arch arm64` 使用 Contains，可误选先出现的 arm64e；增加 checked 精确匹配补丁，与原有 iOS ApplePushService 平坦路径补丁共同记录 UPSTREAM。tag 同时核对固定 commit，package verifier 核对 commit/补丁声明。CPU_SUBTYPE_ARM64_V8 使用 go-macho v1.1.245 实际名称 v8，补上 inspector CI fixture。允许本机只对临时上游文本应用补丁和 Python/shell 静态检查，不编译/运行 helper；PATH 版所需兼容性已说明。
- 头文件预览：以 O_NOFOLLOW/O_NONBLOCK 的 fd 打开后 fstat 普通文件，避免检查后被替换为 FIFO 导致阻塞，继续限制读取 8 MiB + 1。正则/富文本构建移到串行可取消后台 queue，主题/字号切换丢弃旧 revision，应用时保留选择/滚动；轻量着色限前 1 MiB/50,000 runs，完整已接受文本可读可选可分享。仅 API/源码/diff 检查，未执行 UI。
- runtime 计时范围：本地 metadata 的 30 秒 watchdog 不再包含 summary/ZIP。worker 完成所有任务后通过受检的 finalization IPC 握手进入独立 300 秒收尾窗口；supervisor 拒绝过早/重复/过期转换和未 finalizing 的成功退出，仍按一秒宽限终止取消任务。应用注入每 job 30 秒、ipsw 每镜像 300 秒行为保留。Mac CI 增加 production supervisor 的 Unix socket/子进程 fixture，覆盖成功/漏握手/重复/错误 digest/待启动 job/截断请求/metadata watchdog；仅调用链、脚本/diff 静态检查，未执行 fixture，实际时序待设备。
- 注入 JSON 边界：summary 独立允许 64 MiB，进度/请求保留 8 MiB、done marker 1 MiB；读取失败保留具体错误，读取中增长/截断拒绝，仍用非阻塞/no-follow 普通文件。runtime summary 超限时写入小型失败结果并提示 --image，保留头文件，不再表现成无原因的完成标记失败。Mac CI production reader 增加小 JSON、9 MiB summary、稀疏超限、截断解析、symlink/FIFO、非法上限 fixture；仅脚本/源码/diff 静态检查，回归与实际大应用仍待 CI/设备。
- UIKit 图标/路径：app 优先可选 `_applicationIconImageForBundleIdentifier:format:scale:` 读取系统应用图标，捕获异常/不可用时沿用 bundle PNG，覆盖 asset-catalog-only 应用；图标仍在后台缩成 44pt 缓存。CLI/bridge 真实路径查询用 O_NONBLOCK，避免输出设置/命令行指向特殊文件时路径查询阻塞。UIKit Dynamic Type 属性已从 SDK 头文件确认；本模块仅源码/diff，私有图标 lookup 待真机。
- deb 来源/部署目标：包内 build-info.json 保存 HeaderDump commit、dirty 状态、bundled helper 和 clang/Swift/Go 版本；CI Check package 用完整当前 SHA 强制核对干净源码，报告携带来源与 ipsw UPSTREAM。逐 slice 解析 LC_BUILD_VERSION/旧部署命令，拒绝要求高于 iOS15.0 的二进制。native clang 显式启用 blocks。只做 shell/YAML/内嵌 Python AST 和 diff 检查，没有 deb 可运行 verifier，未写成功证据。
- FrontBoard 请求权限：将 root 写入的请求从 mobile 可控缓存迁至已安装 `jbroot:/usr/lib/hdump/requests`，统一宏供 supervisor/runtime 使用；deb 带 0755 目录，请求 root:wheel 0644。创建以 root runtime 父目录 fd + mkdirat/openat/no-follow 固定位置；runtime 验证 root/不可写请求，supervisor 清理/写入前验证 state/tweak root 拥有且 group/other 不可写，tweak 兼容链接仍可用。修复 root 在 mobile 目录 chown/write 的边界，临时 tweak/过期规则保留。仅源码/脚本/diff，sandbox 下读取和注入仍待设备验证。
- ipsw SDK 隔离：上游 `pkg/dyld/split.go` 的 cgo 硬编码 MacOSX SDK include 会绕过 iPhoneOS sysroot，新增 checked patch 移除；wrapper 显式 -fblocks 支持该文件的 C block literal。UPSTREAM/package verifier 同步第三项补丁名。旧 go-keychain 依赖已源码确认有 ios tag 分流，不凭猜测裁剪上游功能。只做临时文本补丁/AST/shell/diff，完整 Go iOS 链路仍待 CI。
- runtime 畸形指针：`^b3` 原来可生成非法 `unsigned int *name : 3`，现在消费该编码后退回带警告的 void *，嵌套数组保持有效声明。现有 Mac decoder fixture 添加直接/数组中的位域指针，并纳入生成头文件的 clang 检查。仅源码、shell/diff 静态检查，未在本机编译或运行 fixture。
- ipsw 错误诊断：helper stderr 从丢弃改为私有非阻塞 pipe 持续排空，仅保留前 32 KiB，单轮读取也有界，等待持续检查取消/超时。失败时移除 ANSI 颜色、压成有界单行并附在 hdump ERR 内，成功时忽略，不能伪造独立进度记录。现有 Mac supervisor fixture 补上实际主机 shell 的失败/颜色/多于上限/成功伪 ERR/持续噪声超时；本机只做调用链、shell/diff 静态检查，没有执行 host fixture 或设备程序。

## feat/v0.1 接续（2026-12-16）
- 已 fetch 并切到 `feat/v0.1`（接续基线 `15f9885`，57 文件），通读现有 app、CLI、runtime、ipsw、打包与 workflow；没有从零重建。后续逐模块提交并 push 此分支，非 force-push；功能闭环且 Codemagic 产出并检查 deb 后才考虑合 main，合前另记证据。补充材料已从 `origin/main:docs/MATERIALS.md` 读取。
- CLI 目录发现：新增 `hdump list system [--json]`，用可选 dyld cache API 读取完整镜像路径，再合并磁盘与嵌套框架目录；按名称导出也使用同一目录，重名时明确要求完整路径。UIKit 系统页改为消费该 CLI JSON，移除桥内重复枚举。应用发现补上 jbroot `/Applications`，共享缓存路径补上 Cryptex 变体；修正无效顶层 dylib 意外改写前一个镜像宿主的情况。
- 本模块验证：复核可选 API ABI、JSON 字段和调用链，运行 `git diff --check`；遵守 SPEC，未运行构建或设备代码。仍需 Codemagic 及 iOS 15/16 设备验证 cache 枚举和 RootHide 目录视图。
- 审阅中的下一项：runtime 类型编码边界与完成状态；UI 按压反馈、选择/任务状态；README 非官方声明及构建/设备验收证据。既有 `--decrypt` 仍为实验性且未经本次设备验证。
- runtime 编码边界：截断指针统一退回一个 `void *`；缺失/零/超限数组长度、缺失闭合、void/bitfield 元素不再输出错误数组声明，截断聚合类型也以注释和警告保留事实；数字解析防溢出。不可用 Objective-C 标识符表示的 Swift 父类保留注释并省略继承子句，避免产生非法接口名。
- 增加仅由 Codemagic Mac 主机运行的 Foundation 回归程序：指针/数组优先级、方法偏移、嵌套和递归结构体、union、block、协议引用、截断/超限编码及固定的 2,000 个畸形样本；另以 clang 检查生成的聚合声明。当前环境只检查脚本语法和 diff，未编译/运行该程序，不能将这些用例记为已通过。
- UIKit 交互：统一按钮按压淡入淡出与选中反馈（适配 Reduce Motion）、列表/标签反馈和选中色；刷新期间禁用刷新按钮，镜像重载后清除旧索引，运行期间锁定模式。解析 `WARN` 并显示“部分完成”及跳过详情，失败后可浏览保留输出。
- 新增“停止导出”：bridge 以独立 socket 连接 hdump stdin，supervisor 仅在显式环境标记下监听一字节/断连并走既有 SIGTERM 清理；应用无需直接向 setuid root PID 发信号。后台时间到期走相同取消入口。未执行设备代码；取消在 FrontBoard、直接启动、ipsw 下的退出与清理仍需真机检查。
- CI 打包验收：抽出 `impl/scripts/check-package.py`，将 fat 二进制拆分后逐架构核对签名权限（含 `task_for_pid-allow`）、RootHide 依赖、iOS 平台 load command、app 信息/本地化/图标及安装脚本顺序，检查 ipsw 上游许可/commit，输出包含 deb SHA-256 的 `out/package-check.json` 并随 deb 归档。workflow 增加 `feat/v0.1`、main push 触发规则（仍需 Codemagic 项目已配置 webhook）。添加构建输出忽略规则。
- CI 本模块仅通过 YAML/Python AST/内嵌 shell 语法检查；未运行打包 verifier（本机无 deb 和 Apple 工具）。按 MATERIALS 由 supervising agent 触发构建；当前没有新 build ID 或 deb 成功证据，尚不满足合 main 条件。
- FrontBoard 输出收集：将容器文件复制从 root supervisor 移至 mobile worker，仅复制预先确定的镜像目录与 progress/summary/done JSON；使用目录 fd + openat/O_NOFOLLOW 拒绝符号链接及特殊文件，输出天然归 mobile。supervisor 只负责启动、等待与 tweak 清理。worker 在等待时读取容器进度，解决回退路径实时进度缺失；取消/超时不再作为“跳过扩展”而返回成功。源码复核及 diff 检查完成，仍待 CI/真机验证。
- 开源与使用文档：README 中文补齐安装、四页操作、两模式、系统目录 CLI、输出/ZIP/权限/退出码、运行时回退、实验性解密历史限制、Codemagic 与 PATH 回退，明确独立非官方声明；增加自有代码 MIT LICENSE。设置的关于声明和 CLI 文案同步。
- 新增 `docs/VALIDATION.md` 逐项验收表，区分源码、静态检查、CI 和设备证据。当前没有本次提交的 Codemagic build ID/成功 deb；只读 GitHub check-runs 为 0，status API 限流，不能据此认定构建成败。继续在 feat/v0.1，尚未合 main。
- 交付文档：在所有 deb（含显式不带 bundled ipsw 的变体）内安装自有 MIT LICENSE 和中文 README，并在正式包 verifier 中检查。恢复本分支缺失的 MATERIALS，纳入 Yahel 最新分支/合并指示，避免新会话误从 main 从零开始。
- 本轮已非 force 推送的模块：`4599a80` 镜像目录、`145966b` 类型边界/CI 回归、`d066174` UI 反馈/取消/部分结果、`e1199ad` 逐架构 deb 检查、`1792d35` mobile 收集/回退进度、`3c0c717` 中文开源使用文档与验收表。静态检查包括 diff、shell/YAML/Python AST、plist 解析、中英文键一致、README 本地链接；未运行 Apple 编译或设备代码。

## 0.1.0 (2026-12-15)
- 初版：hdump CLI（list/dump/version，runtime + ipsw 两种模式，setuid root、输出归 mobile）、libhdumpruntime 头文件生成器、HeaderDump.app（应用/系统框架/已导出/设置）、ipsw iOS 交叉编译脚本、Codemagic 工作流。
- 代码由 Codex（jarvisai gpt-6.3-astra → gpt-6-astra）编写，Hark 审查；未编译、未上机。
- 已知问题：据 iPhone14,3（iOS 15.1.1，Dopamine RootHide）实机反馈，导出部分 App Store 应用的运行时头文件时，`posix_spawn` 返回 202，目标进程在导出前被终止。
- 接入 FrontBoard 运行时导出回退：隐藏参数 `--launcher auto|spawn|fbs`（默认 auto），直接启动失败后从应用容器收集导出结果并归属 mobile；补充启动权限及 Codemagic 断言。未编译、未上机验证。
- 根据 4fe2fd8 在 Dopamine RootHide iOS 15.1.1 上的反馈（FrontBoard 可打开 App，但 debug 环境被丢弃），改为临时 tweak-loader 注入：bundle 专属请求经 jbroot() 读取、120 秒过期，共用原导出流程并写入容器 tmp；supervisor 在每次 FBS 任务前清除残留，结束时始终移除请求、dylib 副本和 XML 过滤器，保留复制输出及 mobile 归属处理。runtime 已链接 libroothide，Codemagic 已逐架构检查；本次未构建、未上机。
- ipsw 静态模式新增 flexdecrypt 式 FairPlay 解密：root supervisor 选择设备兼容的 arm64/arm64e slice，以可执行私有映射调用 mremap_encrypted（无符号时 syscall 489），在输出目录 .hdump-decrypted 下生成 mobile:mobile、0644、cryptid=0 的副本再交给 worker；App Store 主程序及 .appex 无需启动。运行时跳过扩展时提示使用 --mode ipsw；未构建、未上机验证。
- 紧急安全修复：iOS 15.1.1、Dopamine RootHide、PPL 实机上，对运行中的加密 App Store 应用执行 `hdump dump --mode ipsw`，root hdump 因直接 `mmap(PROT_EXEC)` 原 `MH_EXECUTE` vnode，重复关联已注册的平台主程序，触发内核 panic：`PMAP_CS: attempted associating duplicate platform main binary without matching address space layout`。静态解密改为显式 `--decrypt`（实验性，传递给 re-exec worker）；默认遇到加密镜像提示改用 `--decrypt` 或 runtime。解密前用 `proc_listpids(PROC_ALL_PIDS)` + `proc_pidpath` 比较 realpath，拒绝仍在运行的主程序并提示退出或重启 userspace；root 在 `.hdump-decrypted/.stage-<随机值>/<原 .app/.appex 目录名>/` 下按原文件名复制全新 vnode，并递归复制同 bundle 的 `SC_Info` 普通文件（不允许符号链接，缺失时明确失败），只映射暂存副本，绝不映射原文件。暂存目录 root:wheel、0700，成功、失败及异常退出路径均清理；最终解密副本仍为 mobile:mobile、0644、cryptid=0。保留原有 slice 选择及 ipsw 调用行为；按要求未运行构建或设备代码，需上机验证。
