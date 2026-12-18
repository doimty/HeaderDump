# v0.1 验收记录

接续基线为 `feat/v0.1` 的 `15f9885`。以下是合并 main 的证据要求。2026-12-17 CST 已从
远端 `fix/inspector-host` 快进接入至 `f00a14b`，其中记录了后续 Codemagic 检查与 deb 真机反馈；
用户也明确要求不要重复触发已成功的构建。下方 `a9e592f` 的 NSString 失败是历史记录，不能再
代表当前构建终态。**成功构建的完整 ID/提交对应、deb SHA-256、package-check.json、
host-checks.txt 与最新代码的设备/UI 验收仍需归档；功能闭环未证明，按最新指示不合 main。**

遵守 SPEC 的本机限制：不在此 Linux 环境构建、不运行设备代码。Codemagic 构建由
supervising agent 触发；将构建日志和产物信息写入本文件及 DEVLOG 后继续修复。

最近已推送功能提交为`cc14788`（搜索空结果刷新状态）、`2010612`（启动前旧PID首次退出观察）、
`0ac6757`（嵌套数组尺寸下界检查）、`19cbe03`（CLI主入口rc202完整收割）与`fa8cdbd`（App等待CLI实际终止），
`cf6ec51`（helper/worker中间wait状态）和`18e80ba`（runtime头文件大小写冲突映射），
包含此前`875e9ab`（首次确认FrontBoard退出即释放PID）与`7e33d35`（Clang上下文宏名过滤）。
这些提交均未取得对应构建/deb/设备证据。
当前续接新增嵌套数组最小字节数检查：可确定已超Clang61位限制时仅回退超限层，
外围指针/数组及后续方法参数保留；原decoder/generator回归和头检查增量仅静态核验。
随后补FrontBoard启动前的旧应用退出观察：首次ESRCH结束等待、不重复probe旧PID；
新PID仍须与旧数字不同，成功/错误交接保持。五场景×三API仅静态接线，待CI/设备。
应用/系统页搜索空结果时开始刷新也立即显示读取状态，按当前可见清单判断；
保留原始清单和后台filter/revision，未编译执行UI，待设备交互。
续接新增runtime头文件大小写冲突映射：仅冲突项使用摘要别名，父类/协议import与manifest
统一；真实大小写不同的动态类/协议/category与原clang gate增量仅静态接线，待CI/设备。
随后补HDWait/HDSupervise仅在WIFEXITED/WIFSIGNALED时结束等待，主动收尾共用helper跳过
中间停止报告；四组真实host子进程及模拟wait状态沿原supervisor，尚未编译执行。
桥接层hd_wait及rc202收割也等待实际终止；原supervisor增量抽取精确生产POSIX函数，
真实host成功/65失败/SIGKILL三场景先报告停止，尚未编译执行。
CLI主入口的worker rc202同样复用HDReapChild，先关两端IPC、仅对正PID收割并保留ERR/71；
原helper/worker清理fixture覆盖共用实现的中间停止重试，本次接线仅静态核验，待CI/设备。
当前源码续接补齐Clang上下文宏名过滤：11个object-like builtin不再进入未改名的类/协议/
成员/selector声明；原decoder/generator增加真实动态元数据及既有clang gate覆盖，尚未编译执行。
随后修正FrontBoard首次ESRCH就释放旧PID，独立退出状态保留一秒收集宽限；原supervisor生产
函数抽取增量覆盖宽限中的取消/期限和PID复用不再probe，未编译执行，不作设备通过结论。
此前已推送功能提交为`f544d21`（统一扩展拒绝分类），并含`84469ae`（目录发现的协作取消与
dump监听前移）、`225ed20`（分享入口的后台删除检查）；三项暂无对应构建结果。
本批还包含`ec864dd`（省略成员的逐项预算）、`1da4626`（list取消监听）、
`25c2399`（聚合tag与同名类）、`8e9e95e`（缓存候选筛选）
与`cac1ddb`（完整IPC传输后的期限复查）。这些提交尚无对应新构建/deb/设备结果。
此前推送`a98c87f`（顶层runtime复制清单异常释放）与`f7de2c9`
（局部成员表异常释放及copy后预算检查），新增六个顶层/八个局部真实copy/free边界场景，
沿原generator Mac程序，仅静态核验，尚无对应构建或设备结果。
续接新增IPC完整传输后一秒期限复查：注入/finalization请求和reply最后send/recv跨期仍失败，
十二组合沿原supervisor真实socket入口；单次传输IPC71、外层期限124分类保持，仅静态核验。
随后补共享缓存路径选择：按原顺序非阻塞只读打开并以fstat确认普通文件，拒绝目录/特殊文件/
不可读路径/悬空链接，保留有效兼容链接与规范路径；无候选仍66。原inspector入口新增五位置
隔离、目录/FIFO/链接及优先级边界，纯路径fixture不代表有效缓存格式，未编译执行。
继续修复公共聚合typedef与真实ObjC类同名：统一用显式struct/union tag声明和引用，保留完整类名、
布局、指针/数组/atomic及依赖顺序。原decoder新增双向发现顺序/匿名边界，generator加入真实同名
类和对象属性，两类头沿原独立clang gate；本机仅静态核验，仍待Mac编译与设备样本。
随后让直接执行的list命令在枚举前启用既有UI stdin取消监听，app读取输出失败发出的停止请求
可进入原HDListResult/JSON/逐项检查；终端无通道时沿原行为。仅源码接线复核，已有五个monitor
主机场景不等于list端到端验证，真实列表读失败/断连与143、非UI早退管道仍待CI/设备。
续接补省略成员的逐项预算：协议方法在重复/属性setter省略前、类方法在重复省略前、类属性在
NSObject省略前checkpoint。原generator用真实128条重复方法/属性setter表检查在表内超时124、
copy/free一次及无发布头，预算仅在选中表存活期启用；仅静态核验，未编译或执行。
分享入口随后复用主队列删除路径登记：目录归档前、归档成功后对原目录、所有直接文件分享前
检查重叠删除，使用现有双语提示；回调拒绝时清理本进程临时ZIP。只覆盖检查当时的删除状态，
不预留整个归档期或冻结系统后续读取，尚未编译或执行UI。
目录发现续接补目录/条目/合并/名称匹配与排序后信号检查，取消不返回部分清单，显式应用或
缓存路径不继续回退；dump在目标发现前启用UI监听并在发现返回后保留信号优先。原inspector
fixture以真实临时目录和既有路径转换/信号状态边界覆盖五入口×SIGINT/SIGTERM×预先/途中取消
共20组合，检查130/143、无结果及后续目录不读，另确认重置信号后普通清单。仅静态接线，
未编译执行；单次文件/缓存API与排序需先返回，不承诺固定取消延迟。
扩展启动拒绝的分类改用直接父bundle的大小写不敏感`.appex`扩展名，supervisor与worker共用，
与发现层一致；祖先`.appex`下的主App和相似后缀不再误获跳过资格。原supervisor六组真实IPC
拒绝场景分别检查reply flags和worker错误分类，选中spawn只返回ENOTSUP不启动目标，尚未编译执行。
前批逐模块推送`31fda64`与`c7d85b4`。前者修复协议对象setter的
独立requirement：required属性与optional setter不再因跨段去重丢失方法约束，参数从已接受
属性恢复并诊断；默认/自定义×类/实例四组真实元数据与重复/反向作用域检查沿原generator/
协议头clang入口。后者补后台删除路径保留：确认移除至成功/失败回调期间，重叠新导出与重复
删除拒绝，各操作独立释放token，避免递归删除输出根时吞掉从另一Tab新建的导出。
两项仅完成静态核验，仍待CI和设备证据；当前全量静态suite为82双语键/94字面量调用，其余
检查范围与下文一致。构建须覆盖这两笔与此前`cb2bf51`（FrontBoard完成观察后60秒期限与旧PID
收尾）、`59fe8c4`（Clang所有权/Darwin空值宏名过滤）及前序全部启动修复。
续接还补三个顶层runtime复制清单的异常释放：原generator入口接入三清单×预算/回调异常
六场景，实际copy/free计数和错误/无头文件断言待Mac CI，本机仅静态核验。
局部成员表随后同样补@finally，原fixture再覆盖八类真实复制表的预算中断与嵌套外层清理；
copy后预算检查覆盖空表，仅静态接线核验，仍待CI/设备。
已接入远端`b16e4d3`的设备反馈，构建同时需覆盖
`8f10b38`（缺完成记录诊断）、`5552357`（解密权限SDK/取消/收尾）、`cbf171f`（supervisor收割后期限）及
此前`306177d`（暂存时钟确认及最终终态争用）、
`f171266`（子进程收割/最后诊断后的期限）和`9501654`（FrontBoard提交/回复期限），以及此前全部
小红书启动watchdog修复、显式JSON布尔/公共头宏过滤和缺完成记录的worker诊断。28个注入收尾场景、
helper三场景、FrontBoard15个增量组合及缺失/异常完成记录11场景仅完成源码和CI接入静态检查，
尚无这些提交对应的host-checks/deb/package-check或原机复验，不能标成已交付。

本轮统一静态复核通过5份Python AST、4份shell/postinst与内嵌wrapper、11段Python heredoc、
4份plist/entitlements、workflow6段脚本/指定机型与Xcode16.4/两分支/3产物、82双语键/94引用、
UIKit/字体、8份Markdown/README链接、十类Mac程序入口与注入syntax gate、括号与本批diff。
五份生产抽取已实际执行并逐字比对（含新增APP_WAIT），19类权限边界与4类supervisor迟到收割场景已接入；
这些是文本/静态证据，未在本机构建、执行原生fixture/UI/设备程序，不关闭对应待验收项。
`59fe8c4`后同范围静态检查再次通过，FrontBoard抽取也包含新的真实wait step。宏名过滤另与
固定LLVM源码定义逐项比对，selector关键字白名单不重新放行它们；没有新增编译/运行结论。

2026-12-18新接入的设备日志属于旧安装包`b0351e3`：小红书discover9.59.1启动时仍在dyld
initializer同步导出，触发UIScreen初始化等待并被0x8BADF00D终止。`9a4eb7f`起的异步入口与
后续run loop/裸Class/预算修复没有在这份旧包日志中执行，仍需新deb复验。该设备另报暂存副本
PROT_EXEC映射EPERM；`b16e4d3`的CS_DEBUGGED获取/重试同样未经新构建与设备确认。

| 项目 | 已有源码/检查入口 | 完成所需的权威证据 | 当前状态 |
| --- | --- | --- | --- |
| RootHide 单 deb、app/hdump/runtime/ipsw 路径和包元数据 | `impl/scripts/package-local.sh`、DEBIAN、`check-package.py` | 对应提交 workflow 成功、deb 与 package-check.json | 待 CI |
| 工具链/arm64e ABI/权限签名 | Apple clang/swiftc、两套 Makefile、逐架构 verifier、build-info.json | 编译日志、各 slice 的 iOS 平台/最低版本/RootHide 链接/entitlements 检查通过，clean commit 与当前 SHA 一致 | 待 CI |
| package 中 app 来源一致性 | package-local.sh 在 app make 前独立等待 make clean，独立 app 开发仍支持增量 | 正式打包按本次 ARCHS/SDK/RootHide 参数生成 app，旧 .signed 不遮盖环境变化，删除资源不残留；对应源码/架构/签名/资源检查通过 | shell/顺序/路径静态复核通过，未构建，待 CI |
| ipsw 固定版本 iOS arm64/cgo/签名、上游许可 | `build-ipsw.sh`，tag v3.1.600 + commit e05f48d；checked 精确架构/iOS framework/SDK 隔离/头写入错误传播四项补丁 | iOS 构建通过、UPSTREAM commit/补丁声明、helper 在设备执行成功 | 四项文本补丁已在固定源码应用核验；当前版本待 CI/设备 |
| ipsw 缓存与构建输入一致性 | build-inputs.py，UPSTREAM 的 Inputs-SHA256；package-local 复用前核验及 Check package 当前源码核验 | 改动构建脚本/补丁/头文件名主机回归/entitlements/指纹算法后旧 helper 缓存不能被接受；干净同输入可复用，包内记录与当前源码匹配 | 原四项 Python 临时文件检查通过，新增 Go 回归输入变更/空格路径检查通过；实际构建/包检查待 CI |
| 应用发现与 list apps JSON | CLI 含 jbroot 应用目录、Mach-O 加密检查；Mac inspector 临时应用根/缺失根/错误类型/加密三态 fixture | Mac fixture 通过；设备对比安装应用、版本/路径/可执行文件/cryptid；加密/明文分别 true/false，程序缺失或无效为 null/unknown 且 UI 明确未知；坏根/数量超限失败，深层不可读/条目消失/超过深度跳过且其他应用仍可见 | 已接入真机 JSON/遍历修复，最新行为待 CI/设备 |
| App 加密字段兼容解码 | InstalledApp/DumpImage 共用 decodeLenientBool，兼容 Bool 与旧 CLI 数值 0/1 | true/false 与 0/1 得到相同状态；缺失/null/其他整数/畸形值保持 unknown，只有已知 true 才触发 UI 加密静态预检，实际 CLI 仍重新检查 | 源码已补，静态复核通过，待设备 |
| list images 主程序、Framework、PlugIns、dylib | `HDumpModel.m` + Mac production inspector fixture，含扩展根目录库/嵌套扩展最近宿主/4096 映像边界 | Mac fixture 通过，设备样本目录逐项对比并验证注入分组 | 用例已写，待 CI/设备 |
| 完整共享缓存及嵌套框架发现、名称与路径解析 | `hdump list system --json`、Mac inspector 隔离系统根/错误/深度 fixture | Mac fixture 通过；缓存专属镜像、重名、完整路径、iOS 15/16 Cryptex 样本；坏根/数量超限明确失败，过深/不可读子树和消失条目跳过且浅层镜像仍可见 | 已接入真机深目录修复，最新行为待 CI/设备 |
| 静态共享缓存候选的文件类型与优先级 | HDSharedCachePath非阻塞open/fstat/close；原Mac inspector精确映射全部五候选到临时目录 | 各位置独立可选；排前目录/FIFO/悬空链接/目录链接不遮住后面普通文件、不阻塞；普通文件和有效兼容链接维持优先级且返回规范路径；全部不可用为nil/CLI66。设备验证当前凭据及mobile helper读取和真实缓存格式 | 调用顺序/候选映射/fixture接线静态核验，未编译执行，待CI/设备 |
| 目录递归前消失或替换 | HDWalkApps/HDSearchSystemTree 在 depth>0 的入口 stat 容错，原 Mac inspector 的 HDHostPath seam 指向真实缺失/普通文件 | 父层观察目录后、递归前消失或变普通文件不会抹去应用/系统 sibling，坏顶层根仍 74，数量上限仍失败 | 源码/用例已补，静态复核通过，待 CI/设备 |
| runtime 系统镜像、本地动态库 | `HDDumpImages` + dlopen；本地 worker 状态流/普通日志隔离，Mac files/JSON 捕获用例 | Mac 隔离/真实状态/写失败回归通过；UIKitCore、磁盘 dylib 的 .h、Structs.h 与 summary；目标库初始化噪声不伪造 UI 状态或填满 stdout | 用例已写，待 CI/设备 |
| runtime 加载失败诊断 | 原路径优先，HDHostPath 不同时回退，每次立即捕获 dlerror 并恢复 assertion handler | 成功加载/生成保持可用，两个不同路径都失败时 ERR/69 携带各自原因，无 host 转换时不重复加载；异常退出仍恢复原 handler | 待设备 |
| runtime 加密应用与扩展 | 挂起启动、注入、FrontBoard 临时 tweak 回退，三个 spawn 入口均回收 rc=202 的已创建子进程 | App Store 样本主程序/框架成功；扩展成功或启动受限 WARN/skipped；计划/IPC/清单错误必须 fatal；反复 rc=202 后无僵尸子进程 | 待设备；历史直接 spawn rc=202 |
| 扩展启动拒绝的bundle分类 | supervisor和worker共用HDExecutableIsExtension，检查可执行文件直接父目录的pathExtension.lowercaseString；原supervisor真实socket拒绝fixture | `.appex`/`.APPEX`/混合大小写直接bundle的显式启动拒绝可标记并按原规则跳过；祖先`.appex`下的主`.app`、相似后缀及普通App保持fatal；reply flags与worker诊断一致，超时/IPC/文件/清单错误规则保持 | 六组IPC/shim/两个调用点静态核验，未编译执行，待CI/设备 |
| FrontBoard 请求与输出收集 | `jbroot:/usr/lib/hdump/requests` root:wheel 0755/请求 0644、跨进程锁、mobile collector、Mac production launcher 假服务 fixture | Mac 成功/服务错误/提交异常/取消/PID 查询异常的 PID 交接及 Mach send right 释放回归通过；deb 带请求目录，sandbox 内能读取新路径、并发任务互斥、超时/取消/服务错误后已观察到的新 PID、请求及 tweak 清理，输出归 mobile；复制中 inode/大小变化或提前 EOF/增长报错，不无限跟随新增字节 | 用例/源码已接入；待 CI/设备 |
| FrontBoard 临时状态文件失败 | HDPrepareFrontBoardJob/HDCleanupFrontBoardJob、请求 JSON 与 filter 编码 | runtime 读取/dylib 与 filter 写入/残留目录读取和文件删除失败为 HeaderDump/74，包含操作/完整路径/底层原因；非法数据为 65，finally 清理不覆盖既有启动错误 | 源码已补，待 CI/设备 |
| FrontBoard 无端口回退与提交前取消 | 生产 launcher 旧 PID 查询后/提交前复查 HDInterrupted/记录 submitted，原 Mac 假服务 fixture 覆盖正常/空/缺少 port API 与无 fallback；host kill 仅计数不终止进程 | 两条 selector 保留注入环境；成功/错误/异常/取消保留 PID 交接，实际取得的 send right 均释放；旧 PID 查询期间取消不终止/探测旧应用、不创建端口，端口创建期间取消返回 143（包括无 fallback）、不调用 openApplication/不查询接管新 PID、PID 为 0 | 已接入设备反馈回退，新增取消修复/用例仅静态复核，待 CI/设备 |
| FrontBoard启动前旧应用退出与PID复用 | HDLaunchAppViaFBS首次kill/probe的ESRCH结束原三秒等待；原Mac假服务控制kill返回且不发真实信号 | kill即ESRCH不再probe，probe首次ESRCH后即使数字重现也不再探测/误拒绝；服务成功或错误后新PID仍交caller，保留新旧数字区分；EPERM保持71且无提交，观察退出同时取消143且无端口/提交；三API均释放已取得port，不将观察称原子身份固定 | 五场景×三可用API/生产顺序/原host边界静态核验，未编译执行，待CI/设备 |
| FrontBoard提交/回复跨20秒期限 | HDLaunchAppViaFBS提交selector前起算，在信号量回复及error快照后复查；原假服务fixture用真实semaphore与host时钟/等待边界 | 同步提交过慢与回复恰好/超过期限均124，期限前成功，跨期同时取消保持143；带端口/空端口/缺少端口API都交接观察到的新PID、释放send right且不向假PID发信号；不把不返回的同步调用称已被此guard中断 | 15个增量组合/host声明先于宏/生产顺序及脚本静态复核，未编译执行，待CI/设备 |
| FrontBoard完成后的收集时点 | HDRunFrontBoardJob复用HDFrontBoardOutputSettled；原supervisor fixture精确抽取生产判断函数，仅替换PID probe/显式时间输入 | 已知PID仍活着或EPERM时不提前kill/收集；首次ESRCH立即清PID并以独立exitObserved保留一秒宽限，后续PID复用或缺marker不再probe/kill旧PID，宽限后交worker验证；从未取得PID时complete/timeout终态连续一秒，消失重置；退出无终态仍能结束等待交worker报错；终态先于头文件收集 | 生产抽取/调用链/独立退出状态及模拟PID复用边界静态核验，未编译执行host或FrontBoard，待CI/设备 |
| FrontBoard收集判断跨60秒期限 | HDFrontBoardWaitStep在容器读取与PID/marker判断后复查原期限，沿原supervisor生产文本抽取 | 期限前完整宽限可收集，恰好/超过60秒及PID probe期间跨期均失败124，同时取消仍130/143；首次退出观察即清PID，宽限中取消/到期也不恢复旧PID，未观察退出的PID保留供既有终止路径；首次退出后仍需一秒grace | 原10类边界加宽限期间取消/到期、host宏隔离/实际调用与抽取静态核验，未编译执行，待CI/设备 |
| 应用退出后的缺完成记录诊断 | HDInjectedResults先终态校验，缺失时lstat区分不存在与链接；原JSON fixture精确抽取worker reader | 缺terminal/done报70并携带可执行文件名、注入/启动崩溃及同deb提示；pending/坏terminal仍拒绝，timeout即使缺JSON仍124，坏JSON65、done链接/悬空链接/FIFO/目录74；不将诊断分支作为成功授权 | 11场景及实际生产抽取/脚本静态核对，未编译执行，待CI/设备 |
| 头文件语义 | Mac CI production generator fixture + 类/协议/category/ivar/property/method/type decoder，含 combine:: 空标签、动态注册异常签名/缺失属性类型/非法 accessor/重复 T/G/S keys、category/协议重复属性与同名类/实例属性、协议重复方法/required 优先与同名 +/- selector、关键字声明名与合法 int:/return selector、对象存储指针 ARC ownership 回退、Class 返回的 init-family none 回退 | Mac 样本生成头文件 clang 检查通过；与设备元数据/参考输出核对 required/optional、setter/getter、struct/block/pointer/bitfield、空参数标签、重复属性保留首项并警告且类/实例分别计名、重复 T 与 runtime 首项查找一致且非法首项保留注释回退、重复 accessor 保留首个合法项/先非法后合法可恢复并准确诊断、协议方法每范围一声明/required 优先/optional-only 保留，非法名称及不可恢复的 ownership/method family 回退携带具体 warnings，重复诊断不耗尽独立 warning 名额 | 用例已写，待 CI/设备样本 |
| 防御性解析/Swift 跳过/非法编码 | Mac 主机 `impl/tests/check-type-decoder.sh`，含函数指针/双指针/const 数组指针、struct/union/匿名名称碰撞、零宽 b0 位域对齐屏障、t/T 128 位整数、C11 atomic 值/依赖、j 整数复数、非法方法数组返回/void 参数、qualified void 值/属性、真实 callback ivar/方法 | 正常/畸形/深度/超长回归、指针层级/聚合身份与生成 fixture clang 检查通过，设备不崩溃 | 后续记录已越过 decoder/头检查，完整日志与最新代码对应待归档 |
| 嵌套数组总尺寸 | HDType私有minimumByteSize下界，数组乘法前检查Clang61位字节数上限；原decoder/generator及既有两类头clang gate | 逐维均合限但int/int128/complex/pointer/atomic乘积超限仍带注释回退且warning，外层指针/数组与方法后续参数保留；char及int边界前可声明、指针重置尺寸不误判；不申请巨型数组或估计未知record布局 | 固定LLVM19.1.7 SemaType.cpp/Type.cpp/ASTContext.cpp规则、生产路径和用例接线静态核验，未编译执行，待CI/设备；不证明未知聚合的完整尺寸 |
| 类名与生成公共头类型名冲突 | HDClassIdentifier共用于decoder命名对象、runtime类清单、父类及外部category；原decoder与generator真实动态类元数据，沿独立generated.h/子类头clang gate | id/Class/SEL/IMP/BOOL/objc_objectptr_t/NSZone及已知公共头宏不成为冲突@class；对象回退id并保留合法协议，冲突类/category跳过且保留原名与原因，子类省略冲突继承且仍产出方法；普通类/typedef同名属性与selector校验不受影响 | Apple objc.h与Clang不同种声明重定义依据、调用链/fixture与脚本静态核验，未编译执行，待CI/设备 |
| 聚合tag与真实ObjC类同名 | decoder统一显式struct/union引用、公共头仅tag前置声明；原decoder/generator/standalone clang入口 | 先聚合后同名类、先类后聚合均保留两者；普通/匿名/union、嵌套指针/数组/atomic/按值签名和依赖顺序可编译，真实HD_HDGeneratorPoint与HDUnion_HDGeneratorObjectUnion类头/对象属性仍产出且manifest唯一；无普通聚合typedef重定义，NSZone兼容保持 | 固定LLVM名称查找源码/类型模型/真实fixture/clang接线静态核验，未编译执行，待CI/设备 |
| runtime头文件名仅大小写不同 | 发布前HDUniqueHeaderFiles预留全部原名并分配摘要别名，HDRemapHeaderImports改本地引用；原generator动态CaseHeaders fixture | 大小写不同的两个父类/两个父协议/两个外部category及依赖类/协议共10头，折叠大小写后仍唯一且每份声明独立；两子类各导入正确父类，adopter导入两父协议，manifest与所有import准确、普通名保留、重复输出一致、六别名各有warning；两子类头沿clang gate | 生产发布/引用/字节预算/原fixture接线静态核验，未编译执行，待Mac CI及设备；ipsw生成器不在本模块范围 |
| 公共头宏名在成员与selector位置展开 | HDDeclarationIdentifier排除七个已核对的objc.h/stdbool.h宏，selector沿相同过滤；原decoder协议限定/安全字段后缀与generator动态ivar/property/方法/第二selector/accessor元数据，沿原两类clang gates | bool/true/false/YES/NO/nil/Nil不进入未转义声明及任一selector关键字，省略保留原名/原因；宏getter/setter退回默认accessor，合法BOOL ivar/SEL属性/NSZone方法和HD_YES/NO_0等改名字段仍声明；不靠#undef改变客户代码宏环境 | Apple objc4-818.2头文件文本/生产调用链/fixture与脚本静态复核，未编译执行，待CI/设备 |
| Clang ownership/Darwin nullability宏名 | 同一HDDeclarationIdentifier再排除7个已核对的编译器宏；沿原decoder和generator真实动态元数据/原clang gates | __strong/__weak/__autoreleasing/__unsafe_unretained与__nonnull/__nullable/__null_unspecified不能成为类/协议/成员/selector名，前置声明和协议限定不含冲突，宏accessor回默认；HD___strong与__weak_0等安全改名仍保留，普通ownership类型输出不受影响 | LLVM llvmorg-19.1.7 InitPreprocessor.cpp宏定义及原fixture增量静态核验，未编译执行，待CI/设备 |
| Clang上下文宏名 | HDDeclarationIdentifier精确排除PPMacroExpansion.cpp登记的11个object-like上下文宏；原decoder与generator动态类/成员/selector/accessor元数据，沿原clang gates | __LINE__/__FILE__/__DATE__/__TIME__/__COUNTER__/__FLT_EVAL_METHOD__/__BASE_FILE__/__INCLUDE_LEVEL__/__TIMESTAMP__/__FILE_NAME__/条件__MODULE__不被写成会展开的声明；命名对象回退id并保留合法协议，冲突类/category跳过且manifest/warnings保留原名，宏accessor回默认；前缀tag/编号字段和相似普通名称仍可声明 | 固定LLVM19.1.7注册源码、生产调用链和原fixture增量静态核验，未编译执行，待CI/设备；不声称穷举所有客户端宏 |
| readonly 与 setter 冲突元数据 | 原 Mac generator fixture 动态注册 R/S 两种顺序，包含 @dynamic | 生成头 clang 检查通过；只读属性的冲突 setter 留在注释和具体 warning，属性选项中不保留冲突且 @dynamic 注释不丢失 | 用例已写，待 CI |
| 对象属性 setter 的有效声明 | HDProperty 只从实际输出属性记录 setter，原 Mac generator fixture 动态 class/protocol 元数据与独立协议 clang gate | 命名对象属性不再与 erased id setter 冲突；非法名称/dealloc 注释/readonly/重复属性不隐藏真实方法，首个合法 S 与默认 S 回退一致，被忽略 S 的独立方法保留，类/实例与 requirement 分区保持 | 源码/用例已补，仅静态检查，待 CI |
| 协议对象setter与属性的requirement不同 | HDProperty保存typed setter；HDProtocolHeader按requirement/类实例分区，沿原setter协议真实动态元数据和独立clang gate | required对象属性/optional setter保留一个显式optional方法，默认/自定义与类/实例四组参数为NSString *；重复只留首项，反向作用域同名id方法独立，省略/readonly/同段行为保持，warning携带协议/selector/原因 | 固定Clang/objc4源码与生产/fixture接线静态核验，未编译执行，待CI/设备 |
| 异常 dealloc 返回值与属性隐式 getter | 原 Mac generator fixture 动态协议、生成头 clang 入口 | 精确无参数实例 dealloc 的非 void 结果留在原签名注释和具体 warning；默认/自定义 dealloc 实例属性也保留属性及 dynamic 注释，不能隐式发布非法 getter；正常 void、类方法/类属性、__dealloc 和 dealloc: 继续声明，头文件 ARC 检查通过 | 用例已写，待 CI |
| 对象数组方法参数 ownership | 原 Mac decoder fixture、generator 真实对象数组方法及既有生成头 clang 入口 | 直接/嵌套/Class/命名对象数组参数保留 bounds，带 ownership 注释回退和独立 warning，ARC 声明检查通过；非对象参数和普通对象 ivar 数组不引入无关限定 | 用例已写，待 CI |
| union 对象成员 ownership | 原 decoder fixture 的 id/命名对象/block/数组/嵌套值/pointer-only 边界及 C round-trip 原型，generator 真实 unsafe union ivar/按值方法，沿原 clang gates | union 按值成员用带原因注释的 unsafe fallback，布局/方法类型保留；Class/指针引用不引入多余限定，重复快照幂等，具体 warning 可见，ARC 声明检查通过 | 用例已写，待 CI/设备 |
| 聚合对象类型与下一字段引号 | 原 decoder fixture 连续 id/命名对象/协议对象/指针/atomic/数组/嵌套字段，generator 真实 struct ivar 与非末位 id union 成员，沿原 clang gates | 对象类名与下一字段标签正确分隔，字段标签/类型/顺序保留；不产生 @class count 等假类名，顶层命名对象和方法仍正确解码 | 用例已写，待 CI/设备 |
| 匿名聚合哈希引号边界 | HDTypeDecoder 引号外嵌套扫描，原 decoder fixture 与 standalone generated.h gate | 引号内闭括号不能让不同字段类型复用同一身份，struct/union 各自布局保留；引号内开括号不把后续方法参数纳入身份，独立/参数中的同一类型名称稳定 | 源码/用例已补，静态复核通过，待 CI |
| 合并属性与 category getter 声明顺序 | 原 Mac generator fixture 的真实 category，host-only dladdr seam 固定四个真实 IMP 的符号归属，沿原 clang -Werror gate | 默认/自定义 Class/init getter 的 none 标注在主接口 @end 前且仅出现一次，category 来源保留注释；实例 getter 不吸收同名类方法或普通 category 方法；生成头 ARC 检查通过 | 用例已写，待 CI |
| 只有 @dynamic 属性的 Class/init getter | 原 Mac generator fixture 的真实 @dynamic 属性及声明无实现的默认/自定义 getter，沿原 clang -Werror gate | 确认 runtime 没有方法条目；属性动态信息保留，必要 getter 声明仅补一次、在主接口 @end 前且有 none/来源注释/具体 warning；已有方法与类方法不被代替 | 用例已写，待 CI |
| 无继承关系对象的 init getter | HDNeedsInitFamilyFallback 比较已知receiver/result两向继承，原Mac真实@dynamic默认/自定义属性与实现getter；原独立/预导入Foundation gate及协议预导入检查 | 属性保留命名结果，擦为id的真实getter只在无显式参数时采用属性声明，none/原因只输出一次且位于主接口@end前；父类/自身/id/类属性/initialize续名/无receiver协议不误标；层级查询不retain或初始化custom-RR目标，预算继续检查 | 源码/fixture接入静态复核，未调用clang或执行原生，待CI/设备 |
| 只有协议属性的 Class/init getter | 原 Mac generator fixture 动态协议、property API 无隐式方法断言、默认/自定义 getter 和同名 +/- 范围，协议沿原 clang -Werror gate | 缺失实例 getter 补一次 none/来源注释/具体 warning，在 @end 前且保持属性的 requirement 分区；已有 required/optional 方法不被重复补，同名类方法不抑制实例 fallback | 用例已写，待 CI |
| 生成头文件写入失败 | 原 Mac generator fixture，在输出空目录检查后分别注入类头/公共类型头的目录碰撞 | 两个生产写入出口均返回 HeaderDump/74，诊断含具体文件名与 Foundation 原因，输出目录及已有文件保留；成功声明仍通过原 clang gate | 用例已写，待 CI |
| runtime 每文件发布临时对象 | 依赖校验/普通头发布的局部autoreleasepool，pool外strong missing/failure；沿原Mac generator完整清单/依赖/类头写失败/最终头预算回归 | 每文件辅助对象及时排空，依赖名与NSError跨pool后仍有效，失败仍65/74且保留详情，完整导出/最终预算正常；大应用设备内存与响应另实测，不声称固定内存上限 | 源码/ARC寿命静态复核，原生回归未执行，待CI/设备 |
| 顶层runtime清单异常释放 | HDGenerateHeadersBody三份copy数组各有@finally；原generator fixture调用真实copy、host-only转发free并计数 | 映像类名/全局类/全局协议三类扫描中预算终止或普通回调异常时，选定数组恰好copy/free一次，状态仍124/原异常且无成功清单/已发布头；不retain/initialize目标类，不声称全部嵌套表或固定内存界限 | 六场景接线/unsafe类型/宏隔离/finally与固定objc4源码静态核验，未编译执行，待CI/设备 |
| 局部runtime成员表异常释放 | 类/category方法、ivar、属性/attribute与协议父表/属性/方法复制数组均用@finally，copy后checkpoint；原generator fixture八类真实copy/free计数 | 每类表中断时选定copy/free各一次，所有嵌套外层copy/free相等且零遗留表、仍124/无已发布头；空表/省略条目不绕过预算，查询返回后再释放；unsafe Class传递不触发custom-RR | 八场景/十处member finally/宏隔离/作用域与预算顺序静态复核，未编译执行，待CI/设备 |
| 省略成员的逐项协作预算 | 协议方法/类方法/类属性在早退前checkpoint，沿原generator的真实重复协议描述表和copy/free边界 | 128条重复方法或属性已提供的setter表中，在第32次表内检查返回124；表copy/free各一次，无已发布头/成功清单。重复类方法/NSObject属性省略也先检查，正常声明/独立watchdog保持 | 三循环顺序与两组真实元数据/存活期预算/原入口静态核验，未编译执行，待CI/设备 |
| runtime 超长头文件名与导入 | HDHeaderFile 共用于类/协议/category 文件及父类/协议导入/依赖校验，原 Mac generator 的真实动态元数据与既有 clang gate | 三类恰好255字节叶名不变；超长叶名227字节且同前缀不覆盖，完整声明名保留；manifest指向实际文件、所有导入可解析，父子类/协议头clang检查通过，重复导出映射稳定 | 源码/fixture已补，仅静态复核，未编译执行，待CI/设备 |
| 注入失败标记退出码 | runtime summary 的 errorCode、直接 spawn 失败详情/FBS 完成读取、原 Mac JSON fixture 写盘/读取记录 | token 与双方失败状态验证后保留合法退出码和中文诊断，旧版/布尔/零/小数/非数值/越界回退 70；异常成功标记和清单不能覆盖状态，runtime 失败仍 fatal、不成为扩展启动跳过 | 用例已写，待 CI/设备 |
| 注入timeout的直接退出状态 | HDInjection在写JSON前记住timeout原因，finalizer直接退出124；worker只用同为124的有效失败标记细化已有timeout | watchdog reporter进入finalizer退出时不旁路124，summary/done写失败仍124；有效timeout标记保留具体原因，其他失败标记不覆盖supervisor已给出的124；普通失败仍70后读详情 | 生产入口/worker调用链静态复核，原入口Mac syntax gate与JSON记录124边界已接入，真实finalizer/进程时序未运行，待CI/设备 |
| timeout摘要编码失败后的备用状态 | finalizer以独立encodingError接序列化失败，原超时原因与124单独保留；原production fixture的JSON seam注入Cocoa失败 | 首次编码失败后真实重试的summary/done同为失败、errorCode124、原中文timeout原因不丢；两次均失败仍退出124，无summary/done；非timeout失败分类保持 | 两个新增独立场景/控制流与脚本静态核验，未编译执行；FrontBoard文件读取路径待CI/设备 |
| 生产注入finalizer的主机回归 | CI精确抽取HDInjection.m的HDFinishInjectedDump，配真实HDumpFiles.m；独立子进程/临时目录与Python读回 | 成功0/普通失败70/超时124；summary.json或done.json被目录阻挡时仍124，无成功完成标记；正常记录保留token/同态ok/errorCode/中文原因；不链接constructor/metadata | 新增第九类Mac fixture接入/抽取/脚本静态复核，未编译执行，不能代替设备并发/时序验收 |
| 注入请求执行的启动期限边界 | 同一Mac fixture扩展抽取真实HDRunInjectedDump，仅替换时钟/降权/启动回调/metadata/watchdog投递，文件与JSON保持生产实现 | 准备后或启动放行时恰好30秒及31秒均退出124，清单为空且原因是启动超时；准备已过期不得登记任务，放行过期不得进入metadata；29秒正常完成0；屏蔽timer回调以避免其掩盖显式检查缺失 | 五个新增独立进程场景接入/生产文本抽取与脚本静态复核，未编译执行；constructor起算/真实通知/设备时序仍待CI与原机 |
| 注入summary收尾的绝对期限 | 门控切换记录25秒绝对期限并派生20秒协作期限；成功finalizer在编码前/后、summary实际写盘后检查，同一production fixture模拟时钟 | 及时完成0；返回/真实序列化/真实summary写盘时恰好到期及过期均124，最终summary/done同为失败、images为空且有具体原因；失败改写最多一轮，写盘失败不覆盖124，独立watchdog保持 | 七个新增场景/文本抽取/调用链与脚本静态核验，未编译执行；done写入本身与watchdog并发发布仍待验证，不据此宣称原子化或设备通过 |
| 完成标记写盘跨越注入期限 | finalizer在真实HDWriteJSON(done.json)后复查同一绝对期限，撤下刚写的标记再走失败改写；原production fixture时钟仅在done真实存在后推进 | timer不投递时，done写盘恰好到期或过期均退出124，最终summary/done均失败、images为空、原因明确；此前及时成功/summary写盘/编码失败场景保持 | 两个新增独立进程场景/抽取与脚本静态核验，未编译执行；撤标记与FrontBoard读取、watchdog并发仍待CI/设备，不作原子性保证 |
| 注入完成与watchdog的终态争用 | 共享HDumpFiles终态helper，runtime/finalizer/watchdog与worker/FrontBoard收集同时接入；原JSON fixture真实rename并发/精确抽取worker readers，scheduler四类deadline；暂存后时钟确认见下一行 | pending先被expiry取走或进入finishing，再由最终提交/expiry原子争用finishing；超时获胜即使summary/done均成功也124；最终提交后迟到timer无效，claim/reporter卡住约一秒硬退出不依赖filesystem；缺失/pending/finishing/双终态/坏token/链接拒绝；普通失败保留原码、仅同为124的摘要细化超时原因，终态先复制且后续头复制失败不覆盖124 | 全量静态检查及三份生产文本抽取逐字比对通过，未编译执行原生回归；设备启动、文件系统卡住/提交时点与无PID收集仍待对应CI/deb/原机验证 |
| 暂存收尾的时钟确认与有界最终发布 | 在上一行协议上加入pending→finishing、真实checked.json与finishing→complete最终争用；原finalizer/runner共28场景，JSON fixture时间证据/真实rename竞争及12类worker组合 | 暂存返回时53秒正常、54恰好/55过期均124；没有确认或finishing即使两份成功JSON也失败，错token/缺字段/布尔/字符串/负数/非有限数/链接及特殊文件不能授权；确认写前/写后停滞由独立一秒兜底124，确认已发布而timeout先获胜仍不可反转，最终complete后迟到timer无效；无PID要求complete+checked或timeout稳定一秒 | 本机仅脚本/源码/抽取静态核验，原生用例未编译执行；25秒为暂存后时钟检查，之后确认/最终发布最多另有一秒退出兜底，不声称clock/filesystem/exit原子化；对应CI/deb/两报告/原机仍待验证 |
| 无效getter方法签名后的ARC属性恢复 | HDClassHeader将selector去重与实际声明分开记录；原Mac generator真实dynamic属性/runtime method元数据 | Class/init与已知无关NSString自定义init getter签名参数数不一致而被省略时，primary中仍有恰一次属性类型恢复的none声明；保留属性和签名不一致/恢复原因诊断，原独立及Foundation预导入头可编译 | 生产控制流/LLVM源码依据/fixture与原clang gates静态复核，未编译执行，待CI |
| runtime 头文件清单计数/名称 | HDRuntimeHeaderFiles，在 worker 打开输出目录前使用；原 Mac JSON fixture 真实序列化/读回 | 整数/1.0 与中文唯一 .h 清单通过；布尔/小数/数量不符/空或重复清单报 70，非 UTF-8/路径/非字符串/控制字符（含 NUL）名称报 74，既有身份/顺序和实际文件/mobile 归属检查保持 | 源码/用例已补，仅静态复核，待 CI/设备 |
| runtime 完成状态精确匹配 | HDRuntimeCompletionMatches 共用于成功接收/失败详情，原 JSON fixture 真实序列化/读回组合；生产finalizer显式@YES/@NO且28场景读回严格检查JSON Bool | 新summary/done的ok均为true/false；双方同 token 且 Bool/历史数值 0/1 同态才接受，2/-1/小数/字符串/null/缺失字段、状态不同和坏 token 均拒绝；已匹配失败保留原有 errorCode 规则，成功仍需通过清单/实际文件校验 | 源码/用例已补，仅静态复核，待 CI/设备 |
| 自动导出名称的可见性 | UIKit freshOutput 与 CLI HDDefaultOutputPath 对点号开头的清理名称补 `_`，已导出仍跳过隐藏文件 | 普通/前导点/全点/长中文名称均能创建目录；CLI 默认输出的目录/同级 ZIP 在已导出可见，显式 -o 名称保留；含临时 ZIP 的单组件不超 255 字节，打开结果/分享可用 | 两条自动命名入口/调用链与预算静态复核通过，未运行 CLI/UI，待 CI/设备 |
| UI 取消通道读取失败 | 原 Mac supervisor fixture 独立进程模式，真实 socket/dispatch read source + Mac 专用 recv 边界注入 | byte/EOF/持续连接错误触发 143；EINTR 重试和暂时 EAGAIN 后仍收到停止请求，永久错误不继续任务或忙等，source 释放 descriptor | 用例已写，待 CI/设备 |
| supervisor poll 错误收尾 | 原 Mac supervisor fixture，真实 socket/fork worker + Mac 专用 poll 边界注入 | 一次 EINTR 后正常 finalization；持续 ENOMEM 即使 worker 忽略 SIGTERM 也返回 71，系统原因可见、worker 已回收且 IPC 已关闭，不靠后续 watchdog 才退出 | 用例已写，待 CI |
| supervisor取消清理跨过deadline | HDSupervise最终先检查hdSignal；原Mac supervisor两个独立进程，真实忽略TERM的C/POSIX worker/50ms期限/poll前raise INT或TERM | 已观察取消即使清理越过期限仍130/143，worker已终止回收、IPC关闭；原纯Timeout场景仍124，metadata/finalization最终分派一致 | 控制流/fixture与脚本接入静态核验，未编译执行，待CI/设备 |
| supervisor收割输出worker后的期限 | HDSupervise在waitpid返回已退出worker后复查同一metadata/finalization绝对期限；原Mac supervisor真实worker/socket/握手与host时钟边界 | 未握手metadata退出、已握手成功/失败退出在观察时跨期均124；同时取消保持143；明确记录当前5/300秒测试预算，不向已reap PID/进程组发信号，IPC关闭且worker已回收 | 四场景及生产顺序/原waitpid透传/独立取消入口静态核验，未编译执行，待CI/设备 |
| helper/worker中间wait状态 | HDWait/HDSupervise只接受终止状态，HDReapChild共用主动清理/rc202收割，CLI主入口worker拒绝也在关闭两端socket后调用；原supervisor真实host shell或C/POSIX worker与waitpid边界 | 非阻塞wait先报告一次停止仍走真实成功/finalization或超时/永久poll错误路径；阻塞清理再报告停止也须实际reap，最终分别0/124/0/71，ECHILD、诊断fd/IPC关闭、无reap后信号。主入口仅正worker PID且rc202时收割，仍ERR/71。已有取消/期限/错误分类保持，不自动恢复目标 | XNU xnu-8019.41.5 kern_exit.c的P_LTRACED/W_STOPCODE依据及四场景/生产接线静态核验，未编译执行，待CI/设备；内核wait无新增硬时限 |
| App桥接层中间wait状态 | hd_wait循环只接受实际退出/信号终止，hd_spawn的rc202调用它收割；原supervisor精确APP_WAIT抽取 | 模拟停止报告后仍真实waitpid收割host子进程，成功0、普通65、SIGKILL137均精确保留且ECHILD；原EINTR/永久wait错误127及pipe等待/取消归属保持，不链接UIKit或自动恢复目标 | 三场景/生产抽取逐字比对/桥接调用顺序及原入口静态核验，未编译执行，待CI/设备 |
| worker 注入/finalization 回复 poll 错误 | 原 Mac supervisor fixture，真实 socket 与预置 reply、Mac 专用 poll 边界注入 | 两条等待路径 EINTR 后成功，永久 ENOMEM 立即返回 HeaderDump/71 与系统原因，注入真实超时保持 124；请求种类正确，caller-owned channel 保持可收尾 | 用例已写，待 CI |
| 完整IPC消息传输后的期限 | HDSocketTransfer在完整send/recv后复查原一秒deadline/取消，原supervisor fixture通过真实socket仅推进host clock | 注入/finalization×send/recv×及时/恰好/过期十二组合：及时成功、单次跨期IPC71，外层期限124与取消优先保持；消息已投递不重发、request正确且仅一次、迟到send不再读排队回复、fd保持caller-owned | 生产顺序/真实send-recv透传/原host入口静态核验，未编译执行，待CI/设备 |
| worker finalization回复期限 | HDRequestFinalization在poll后及正文读取后复查原两秒单调时钟期限；原supervisor fixture的真实socket与poll/recv延迟 | 无回复、poll延迟后可读成功回复、正文读取完成才过期均返回124和明确timeout原因，迟到回复不能返回成功；真实UINT32_MAX请求已发送，caller-owned channel保持打开；EINTR/永久poll失败与取消原规则保持 | 三场景接入/控制流/脚本静态核验，未编译执行，待CI/设备 |
| worker注入回复读取跨期限 | HDRequestInjectedJob在进度快照和完整回复读取后复查原100秒期限；原supervisor fixture的真实JSON/socket及host-only clock/read/recv边界 | 进度读取或回复正文读取期间跨期限均返回124和具体timeout原因，不接受排队的成功；真实job请求已发送，进度超时先于回复消费，caller-owned channel保持打开；正常回复/进度去重/取消保持 | 两场景/系统声明先于宏替换/退出码与调用链静态核验，未编译执行，待CI/设备 |
| helper/注入子进程收割后的期限 | HDWait在真实waitpid收割与最后诊断排空后复查原deadline；原Mac supervisor以真实shell/pipe/waitpid加host-only clock边界 | 收割返回或最后diagnostic read跨期不接受exit0，返回124/具体原因；同时取消保持130，永久读取错误保持74；已经reap的PID/进程组不再发信号，child已回收且诊断fd关闭 | 三场景及forced-include真实系统声明/宏隔离/生产错误优先级静态复核，未编译执行，待CI/设备 |
| 注入进度同数量换映像 | HDRequestInjectedJob 同时按 done/item 去重，原 Mac supervisor fixture 真实socket/JSON/输出捕获 | 第一张完成和第二张开始虽done相同仍显示新名称；完全重复记录不重发，base/全局total与中文输出正确，真实请求/完成回复仍成功 | 源码/fixture已补，仅静态复核，未编译执行，待CI/设备 |
| 注入进度计数类型 | HDRequestInjectedJob 转整数前检查CFBoolean/精确数值/范围，原Mac supervisor fixture单映像与双映像真实JSON/状态捕获 | true/false、小数、负数、越界、错误total、字符串/null不能伪造PROGRESS；0.0/1.0等整数值可用，坏快照不改变去重状态，后续正常换映像/最终回复可继续 | 源码/fixture接入静态复核，未编译执行，待CI/设备 |
| 启动期限转 metadata 窗口 | HDInjection 在 timerQueue 重设25秒前比较单调时钟 launchDeadline | 启动放行已晚于30秒但timer事件尚未投递时，仍报124/失败summary且不开始metadata；未过期正常进入20秒协作/25秒独立窗口 | 源码顺序静态复核，现有Mac scheduler fixture不覆盖真实注入入口边界，待CI/设备 |
| 启动期限的计时起点 | HDInjectedEntry 进入时记录单调时钟期限，HDRunInjectedDump 只给timer剩余时间 | 主队列排队/后台请求准备不重新获得30秒；准备结束时已过期则失败summary/124且不提交metadata，准备阻塞仍由CLI兜底，正常启动保留原窗口 | 源码/顺序静态复核，真实入口沿既有Mac syntax gate，未编译执行，待CI/设备 |
| CI 真实注入入口类型检查 | Native regressions 对HDInjection.m单独-fsyntax-only/ARC/blocks，使用已有host RootHide头，不链接或执行constructor | host-checks包含该生产入口的编译器检查通过；不代替iOS编译、生命周期/期限时序和最终标记行为验收 | gate已接入，仅脚本/源码静态核对，本机未调用clang，待CI |
| 注入挂起创建期间取消 | HDSpawn 在 SIGCONT 前检查信号；原 Mac supervisor 独立 --cancel-suspended-spawn，fake spawn 返回真实已停止的 C/POSIX 子进程并触发取消 | 创建期间取消不发送 SIGCONT、不运行目标初始化，目标与 worker 均已终止回收、IPC 关闭，143/128+signal 保留且不继续 persona/FBS 回退 | 源码/fixture 接入静态复核通过，未编译执行，待 CI/设备 |
| helper 诊断管道 read 错误 | 原 Mac supervisor fixture 真实 pipe/shell，host-only read 边界，一次 EINTR/EAGAIN 与读到 PID 行后永久 EIO | 临时错误后真实 helper 仍可成功；永久错误返回 HeaderDump/74/具体 errno 和前缀，忽略 SIGTERM 的 helper 已终止回收、诊断 fd 关闭；不是 0 或普通超时，取消状态仍优先 | 用例已写，待 CI/设备 |
| Foundation 自身接口与依赖组合 | 公共类型头仅 objc/objc.h/NSZone 前置 typedef，外部 NSObject/NSProxy 根按需导入；Mac inventory 边界选择真实 NSString/NSProxy 元数据 | Mac 生成的 NSString/NSProxy 头单独 clang 检查通过，不被 umbrella 提前定义；普通应用头在预导入 Foundation 后仍通过；设备 Foundation/shared-cache 样本验证 | 用例已写，待 CI/设备 |
| JSON 标记与大清单 | Mac CI production JSON reader/writer fixture、8 MiB 请求/进度、1 MiB done、64 MiB summary | 正常/9 MiB summary、超限/截断/链接/FIFO 回归通过；解析失败为 HeaderDump/65，写入失败为 HeaderDump/74，保留文件名和底层诊断；设备大应用 summary 验证及具体错误 | 用例已写，待 CI/设备 |
| 输出目录创建/读取失败 | HDPrepareOutputDirectory；原 Mac files/JSON fixture 仅替换初始 geteuid 查询，真实文件分别阻挡目录自身/祖先 | 创建失败为 HeaderDump/73，完整路径/底层原因可见且原文件保留；读取失败为 HeaderDump/74；权限与已有非空目录仍拒绝 | 创建用例已写，待 CI；读取失败待 CI/设备 |
| 静态准备工作目录错误 | HDPrepareStaticRequests 自身的 .hdump-decrypted 创建与 worker 起始目录读取 | 失败分别为 HeaderDump/73、74，保留路径/底层原因；创建失败后恢复 supervisor 凭据，默认加密拒绝仍发生在创建前 | 源码已补，待 CI/设备 |
| 静态 Mach-O、共享缓存 | `HDumpStatic.m` + 固定 ipsw flags | 未加密文件、fat slice、缓存镜像生成有效 .h | 待设备 |
| ipsw 产物中的 .h 目录 | HDStaticHeadersExist 先验证条目类型，目录继续递归、仅普通 .h 校验计数 | 镜像名以 .h 结尾仍可接受目录内有效头；空 .h 目录不能算成功，链接/特殊/错误归属保持拒绝，非空普通头继续 inode/owner 检查 | 源码静态复核通过，未执行，待设备 |
| ipsw 头文件写入失败 | 固定上游 writeHeader 精确补丁 objc-header-write-errors，UPSTREAM 与 Check package 要求四项补丁来源 | 普通写失败携带路径并返回非零，部分 .h 不能变成 OK；长叶名在发布前统一映射，完整父路径过长仍传播错误，helper stderr 保留具体原因 | 固定源码补丁应用/分支静态核验通过，新增标准库主机用例未 Go 编译/执行，待 CI/设备 |
| ipsw 长头文件名与引用 | 同一补丁的 headerFileName 共用于 writer/两类 include/三处 umbrella 清单，build-ipsw 抽取真实函数的标准库主机回归，测试源码纳入缓存指纹 | 普通名及 255 字节保留；超长中文/emoji/同前缀类名缩为最多 227 字节、保持 UTF-8 与稳定全名 SHA-256，文件及引用一致、不覆盖前 50 字节同名短文件；写失败仍含路径并非零 | 固定源码补丁/fixture 抽取与接入静态复核通过，Go 回归未编译执行，待 CI/设备 |
| 加密默认拒绝 | supervisor 与 re-exec worker 都解析 `--decrypt` | 不带 flag 得到指定 ERR 且不解密；UI 提示改用运行时 | 待设备 |
| 实验性 FairPlay staging | `HDumpDecrypt.m` | 运行中拒绝、最近 bundle/SC_Info 缺失/链接拒绝、全新 vnode、清理、mobile 0644/cryptid=0 | 历史 panic；缓解未验证 |
| FairPlay EPERM后的权限准备 | HDDecryptAllowExecutablePages，CI抽取真实helper、仅替换进程/时钟/syscall边界的Mac fixture；不依赖缺失的iOS ptrace头 | 已有CS_DEBUGGED不fork；其他情况只在私有child正常退出且父标志实际就绪时重试一次；两秒期限/取消、trace stop/异常wait收尾、无child或已reap不kill、原始失败与实际退出分类保留 | XNU PT_TRACE_ME/cs_allow_invalid/wait源码及公开iOS SDK头清单已只读核对，19场景与脚本静态核验，未编译执行，待CI/设备；不据flag推断AMFI/PPL一定允许 |
| 权限、输出真实路径/归属 | mobile worker、root supervisor、host path/jbroot | mobile/root 调用、501:501 输出、不在 jbroot、空目录/ZIP 防覆盖 | 待设备 |
| ZIP 归档格式和取消清理 | Mac CI production writer fixture + Python zipfile | 中文/嵌套/空/多块输入 CRC/字节、空根及中文多层空目录的条目/Unix+DOS 属性与解压结果、拒绝链接/FIFO、防覆盖、持续增长输入及时失败、不跟随新增字节，取消不发布归档且保留头文件 | 已接入真实 CI 的 /private 路径修复，完整日志待归档 |
| PROGRESS/OK/ERR、超时/信号/取消 | CLI 协议、30s metadata/300s 收尾等待、有界 helper 诊断、Mac supervisor/files fixture、UI socket | host 握手/正常 EOF/报错关闭/断连停滞/截断协议/watchdog/噪声 pipe/长中文 IPC 与 32 KiB helper 截断/emoji 边界/孤立 surrogate/异常后 reap 与 fd 关闭/SIGINT=130/SIGTERM=143/预先取消不启动 helper 回归；设备直接启动/FBS/ipsw 进度、取消后不再 persona 重试或 FrontBoard 回退、stdout 写失败或 dump/help 状态通道关闭后返回 74、FBS 超时且容器不完整仍返回 124、预检与解密的实际信号码、具体错误、超时/停止清理和非零退出 | 用例已写，待 CI/设备 |
| list 输出与早退管道 | 文本逐行检查 printf、JSON 写入/最终 fflush 检查 | 文本/JSON list 接提前关闭的管道安静退出 0；首个 EPIPE 不被后续元数据格式化覆盖，其他 stdout 写入错误仍 ERR/74，完整列表字段保持 | 源码已补，静态复核通过，待设备 |
| list 信号退出状态 | 直接命令 HDListResult 消费既有 signal handler 状态，枚举后/元数据项/文本行/JSON 编码后/最终输出出口检查 | apps/system/images 的文本/JSON 收到 SIGINT/SIGTERM 后返回 130/143 与 ERR；空列表、枚举失败、输出失败或同时 EPIPE 均不覆盖已观察到的信号，未中断的 head 管道仍安静 0 | 调用链/出口静态复核通过，未运行 CLI，待 CI/设备 |
| list 的UI取消通道接入 | list解析选项后/枚举前调用既有HDMonitorCancellation；app双pipe失败调用CommandHandle.cancel，原monitor已有五类host场景 | apps/system/images读取输出失败后，socket byte/断连进入原中断检查并返回143，监听设置失败保留实际错误；正常列表与终端无通道的head/EPIPE仍可用。取消为协作式，进行中的文件系统调用/阻塞写需返回 | 入口顺序/三list路径/双pipe失败/既有monitor接线静态复核，未新增独立原生程序或执行端到端列表，待CI/设备 |
| 目录发现中的协作取消 | HDumpModel目录/条目/合并/解析/排序后共享信号检查；dump监听前移到目标发现前；原inspector真实目录fixture | 应用清单/显式App解析/应用映像/系统清单/显式缓存路径解析在预先或途中取消时不返回部分结果、不走显式路径回退、不读取后续目录，SIGINT130/SIGTERM143；无信号时原深度/错误/数量/缓存规则保持。单次API与排序需返回，非固定时延 | 五入口×两信号×两个时点共20组合及恢复清单、原入口和实际打包链接静态核验，未编译执行，待CI/设备 |
| 原生中文 UI、四个 Tab、浅/深、Dynamic Type、44pt、对比度 | UIKit、Theme、zh-Hans/en，无 SwiftUI/等宽字体，输出子目录名按 UTF-8 字节预算，大目录搜索用可取消后台队列/结果 revision | iPhone14,3 iOS15.1.1 截图/操作、VoiceOver、大字体、按压反馈/对齐、长中文应用名仍能创建独立导出目录；连续输入/清空/刷新期间只应用最新查询，应用/系统页刷新失败保留已有目录且离页后返回仍可见错误 footer，首次失败有重试；详情空映像仅一个加载/重试行，重试立即清除旧错误/展示 spinner，加载中禁用重试和导出，有结果才展示全部映像；含元数据 warning 的成功结果不误报跳过映像 | 待设备；文案键静态一致 |
| 已导出预览/ZIP 分享/Filza/删除/设置 | UIKit controllers，扫描中刷新合并/部分读取失败 footer、逐项属性读取错误隔离、目录分享新快照/重复请求合并、后台可取消搜索、预览页内读取状态 | .h 比例字体高亮、预览读满初始大小且读取期间截断/增长明确报错、读取失败在切 Tab/其他呈现后返回仍可见、大目录连续查询/清空/扫描刷新仅显示最新过滤结果、分享有效 ZIP、删除子文件后分享父目录不含旧文件、快速连点仅一份归档、归档中切页/弹窗后不展示且临时快照清理、Filza 真路径、活动目录/最终 ZIP/同级 ZIP.UUID.tmp 均不能分享或删除、自定义中文/空格路径有效且内部控制字符被拒绝；扫描时切换输出根/导出完成后新结果可见，总览 footer 在任务持续运行时更新进度且不重扫/替换列表，消失项不丢后续 sibling，历史根错误可见，已浏览目录被外部删除后刷新显示读取错误 | 待设备 |
| 直接文件分享时的当前类型 | 公共 share 入口在呈现系统分享前以 lstat 检查普通文件，覆盖列表文件/预览头文件/目录 ZIP 快照 | 扫描或预览后删除文件、替换为链接/目录/FIFO 时显示具体错误而不呈现分享，自己的临时快照失败后清理；正常文件分享可用 | 待设备 |
| 分享快照清理的实际归属 | ExportFiles 仅记录/消费本进程成功创建的精确 ZIP URL 到目录映射，主队列交付/清理 | 真实快照在分享结束/离页/当前文件检查失败后清理；直接分享用户位于 app tmp 中同名前缀 HeaderDump-Share- 目录的文件时，原文件与目录不被清理，重复清理无作用 | 源码/调用链静态复核通过，待设备 |
| 长目录名的临时分享ZIP | ExportFiles.archive在独立UUID目录内按Unicode scalar将ZIP前缀限制为251个UTF-8字节 | 普通名称保留，252–255字节ASCII/中文/emoji目录的分享叶名含.zip不超过255字节且UTF-8完整，归档内容及源目录保留；并行/相继快照仍各用独立目录，离页清理准确 | 字节预算/调用链静态复核，未执行UI/协调归档，待CI/设备 |
| CLI同级ZIP与临时文件长名 | HDWriteZipForDirectory对超过210个UTF-8字节的目录叶名使用完整字符前缀140字节以内+完整SHA256，保留现有.zip.UUID.tmp发布方式；原ZIP fixture/独立Python解包器 | 210/211/251/252/255字节ASCII、255字节中文、252字节emoji与同前缀两名称都能创建ZIP，临时组件≤255字节、目的路径不同；包内及解压目录名完整、CRC/中文头正确、重复/取消保留旧包且无临时残留 | 生产字节预算/命名与UI自动名边界静态核验，九样本接入原CI，未编译执行native writer或Python实包解压，待CI/设备 |
| 后台删除结束后的导航 | 删除成功后仅被删目录页仍可见且位于导航栈顶才 pop，其他情况刷新文件列表 | 当前目录删除成功正常返回父页；等待期间进入子目录/切 Tab 时不弹出后来页面或改变隐藏栈，离页的已删目录再次出现时可见读取错误 | 待设备 |
| 后台删除失败与部分删除 | 独立 deletionError、空态/footer、失败后重新扫描、双语文件名/底层诊断 | 删除失败时切页/切 Tab/打开分享面板不丢错误，返回后仍可读；扫描成功不清掉操作错误，下一次确认删除时清除；递归删除部分完成后列表反映现状，只在发起页可见且无其他呈现时弹窗 | 待设备 |
| 后台删除期间的新导出与重复删除 | ExportFiles主队列按UUID保留解析路径，ExportJob在状态变更/CLI启动前检查重叠；成功失败回调先释放自己的token | 大目录递归删除中切Tab/改设置后，重叠新导出拒绝且不改变原任务状态，重复/祖先/后代删除拒绝，兄弟路径可用；成功/失败/页面释放均释放对应保留，不解除其他并行删除，允许完成后重试 | 调用顺序/双语82键/95lookup/九组路径文本边界静态检查，未执行Swift/UI，待CI/设备 |
| 分享入口与正在删除的路径 | checkShareAllowed复用canDelete与isBeingDeleted；目录归档前/成功后检查原目录，公共share覆盖预览头/ZIP行/临时快照 | 已登记删除的相等/祖先/后代路径不能开始分享；后台归档完成时原目录仍在删除则清理临时ZIP并提示；兄弟路径及删除结束后可重试。只检查当前状态，不预留整个归档期或冻结系统后续读取 | 主队列/入口/原路径复查/清理与双语接线静态核验，未执行Swift/UI，待CI/设备 |
| 后台分享归档失败 | 独立 archiveError、空态/footer、目录名/底层原因双语文案 | 切页/切 Tab/其他呈现后返回仍能读取失败，扫描成功不清除、下次归档清除；成功但不可呈现的临时 ZIP 仍清理，仅可见栈顶且无其他呈现时弹错误 | 待设备 |
| 中文开源说明与非官方声明 | README、MIT LICENSE、模块文档 | 文档与实际行为一致、上游许可随包 | 源码已补；随包证据待 CI |
| runtime 会话目录创建/容器清理 | mobile worker 创建 .hdump-NNN、mobile collector 完成复制并关闭 fd 后删除临时树 | 创建失败为 HeaderDump/73，收集后清理失败为 74，包含完整路径/底层原因；均 fatal，既有启动/超时/取消错误仍优先 | 源码已补，待 CI/设备 |
| 显式 cache-only framework target | CLI fallback 复用 HDImageNameFromFrameworkPath，原 Mac inspector 只有 plist 且 executable 名不同样本 | 磁盘文件优先；无磁盘文件时依据有效 CFBundleExecutable 形成 install path，runtime/ipsw 接收相同解析结果，不能按目录名误猜镜像 | 用例/源码已补，待 CI/设备 |
| 元数据扫描不初始化目标类 | 类清单仅存 NSValue 裸指针，Class 局部/参数显式 unsafe，原 Mac generator 的真实未初始化类/custom-RR +retain 计数与生成文件检查 | 主清单及重复/loaded-only/外部category/失败导出前后目标 +initialize/+retain 计数均零且声明仍产出；小红书/UIScreen 样本不再因 retain 类触发主线程初始化等待 | 已接入真机 watchdog 原因修复，源码静态复核，Mac 用例未执行，待 CI/设备 |
| 头文件发布阶段协作预算 | decoder 前置声明/union/聚合字段与生成器 adoption/依赖/preamble 循环检查、最终头写入/清单组装后的检查；原 Mac generator 的实际最终文件失效用例 | 早期遍历和最后文件写入期间预算失效均报124，无成功清单，已生成头可保留排查；长循环分片、主线程响应与独立 watchdog 保持 | 源码/fixture 已补，仅静态复核，未编译执行，待 CI/设备 |
| 已加载映像与最终进度预算 | 原 Mac generator 链入真实 HDumpRuntime.m，host-only dlopen 计数，dyld清单逐项检查且请求路径只解析一次，最外层完成进度后复查 shouldContinue；单映像helper的错误/结果在pool外strong持有后发布 | 未加载映像69/ipsw建议、不创建输出且不 dlopen；dyld查找预算失效为124而非69；已加载真实镜像生成头且零 dlopen，最终进度写入期间预算失效仍124/无成功映像清单，保留实际生成头；错误domain/code/详情跨每映像pool后仍可读，无悬空对象 | 源码/fixture 已补，仅静态复核，未编译执行，待 CI/设备 |
| 注入启动完成后后台导出 | HDInjectionScheduler 的通知/主队列/最外层 idle 门控，HDInjection 先主队列再后台准备请求、loaded-only 导出、分片预算/独立 watchdog；Mac scheduler 五场景（launch-only/active-only/晚请求/扩展/启动source内嵌套循环）与 generator 预算/硬 deadline 用例 | constructor/启动通知栈不 dump，请求准备不由constructor直接发到全局队列而提前执行；嵌套run loop不能提前放行，外层idle后后台恰一次且任务运行期间主队列响应；单个生命周期事件即可调度，晚请求不丢状态，重复通知不重入；不主动初始化 UIKit 或加载新 target 镜像，20s 协作/25s 独立/启动30s/CLI60s/IPC100s 超时正确；watchdog reporter返回后立即调用124退出、卡住则触发后约1s兜底124，取消主动宽限但仍须核验并发finalizer/完成标记竞争；discover 9.59.1 原场景不再 0x8BADF00D；对应 deb/检查报告与设备复验 | 真实崩溃已记录并接入修复/回归；仅静态复核，新原生用例未执行，待 CI/设备 |

## 当前启动 watchdog 修复验收

Yahel 反馈小红书 discover 9.59.1、iOS15.1.1：HDInjectedEntry 在 dyld initializer 内同步
进入生成器，UIScreen initialize 等待主线程超过20秒，watchdog0x8BADF00D。修复功能提交
依次为 `b0351e3`（不 retain 目标类）、`9a4eb7f`（启动完成后后台执行与分片/超时）、
`73f614c`（main 前快照并清除注入环境）。后续 `7176142` 确保 JSON/文件收尾阻塞时也能
独立硬退出，`d095244` 补齐 FrontBoard 文件请求分支的 DYLD 环境清理，`1a6d355` 隔离四类
调度回归并验证任务内主队列响应，`67a5b5d` 将20秒协作预算延续到最终头文件/清单发布。
接续 `ebbd4fe` 复查最终映像进度回调后的预算，`8c00649` 将 dyld查找纳入协作预算且请求路径
只解析一次，`ee34e44` 检查 custom-RR 类零retain/initialize，`63c114d` 增加最外层 run loop
idle 门控与嵌套启动 source 回归，避免仅排主队列就提前放行。
随后 `62973cb` 让请求准备先经主队列再提交后台，避免全局任务早于constructor返回；
`6f0196c` 修正每映像pool内直接写出NSError的寿命，以pool外strong变量接收helper结果再发布。
接续 `0ad0eea` 在全局方法/协议归属扫描复用映像 UTF-8 字节，避免为无关映像反复创建字符串；
`c9fb104` 让 watchdog reporter 返回后立即调用 _exit(124)，取消原主动一秒宽限，卡住仍由独立
队列一秒兜底。该补丁不构成原子化完成标记/超时协议，并发 finalizer 的结果仍需实测。
均已非 force 推送 feat/v0.1，未合 main；下一次验收构建须覆盖以上全部提交。

`73f614c` 静态检查通过：5 Python、4 shell/postinst、4 heredoc、4 plist、workflow6段脚本/
指定工具链、81双语键与格式、UIKit/字体、Markdown UTF-8、八类 Mac fixture 接入和本批 diff。
新增未初始化类计数、真实生成预算到期、启动通知/晚请求/扩展调度用例均未编译执行。
`67a5b5d` 再通过5份 Python AST、4份 shell/postinst、5段内嵌 Python、4份 plist、workflow
6段脚本/指定工具链/分支/产物、81双语键/格式/引用、UIKit/字体、Markdown UTF-8、八类 Mac
回归接入及本批 diff 静态检查。单个生命周期事件、后台任务中的主队列响应、最终真实文件落盘
后预算失效、reporter 返回/卡住仍124退出等新增原生场景均未编译执行。
`63c114d` 同范围静态检查再次通过（5Python/4shell/5heredoc/4plist、6workflow段、81双语键、
UIKit/字体、8Markdown、八类原生入口/五个调度场景及diff）。主机 generator 已链接真实
HDDumpLoadedImages 入口；其未加载拒绝/零dlopen、dyld预算、最终进度预算，以及 custom-RR
目标类计数和嵌套 run loop 场景均已接入，但尚未编译执行。
`6f0196c` 同范围静态检查通过，另核对 main→background准备顺序、每映像strong writeback/
pool排空/错误发布与进度顺序；原未加载69/dyld124/最终进度124回归会读取返回错误，尚未编译
执行。公开GitHub check-runs为空、status pending且statuses为空，不能据此判断Codemagic终态。
`c9fb104` 同范围静态检查通过（5Python/4shell/5heredoc/4plist、6workflow段、81双语键、UIKit/
字体、8Markdown、八类原生入口/五个调度场景及diff）。watchdog-return 现排入100ms后 exit99
作为晚完成竞争用例，要求真实 watchdog 先以124退出；watchdog-stall 保留阻塞兜底。两用例
尚未编译执行，不能用脚本接入代替实际时序结论。该 SHA 公开 check-runs/Actions 均0，status
pending且statuses空，未取得可验证的构建终态。
不得将静态检查写成设备崩溃已修复。还需对应 workflow 成功、deb/SHA-256、package-check.json、
host-checks.txt，以及原设备小红书全映像/单映像、UI启动可交互、超时/取消/输出清理复验。

随后 `cc518d4` 补齐 runtime 超长头文件名、父类/协议导入与 manifest 一致性，`dbfe34f` 修正
worker只按done去重而漏发同数量新映像名。两项分别新增到原 Mac generator/supervisor 入口，
未编译执行；下一份源码验收须覆盖这两笔，仍包含此前全部启动watchdog修复。
`dbfe34f` 本机全量静态检查通过（5Python/4shell/5heredoc/4plist、6workflow段、81双语键、
UIKit/字体、8Markdown、八类回归入口与本批diff），新增真实动态元数据/长名头clang入口和
真实socket/JSON/PROGRESS输出捕获均仅检查接入，不能当作原生用例、deb或设备通过。

`e64fb3e` 补上timer重设前的单调时钟启动期限检查；随后 `a964464` 按文件排空依赖校验/
普通头发布临时对象，并在pool外strong持有依赖名/错误。`9938687` 新增真实HDInjection.m的
Mac syntax-only/ARC gate，八类运行回归数量保持，不在host执行constructor。本机只完成全量
静态suite与pool/ARC/命令接入核对；无编译、原生或设备执行、内存测量、新build ID/deb。
下一次构建和设备验收应覆盖 `9938687` 及其全部前序修复，不能据新增gate关闭时序/交付验收。

接续 `fd93a1e` 将启动期限从注入入口起算，主队列排队和后台请求准备只消耗剩余时间；准备
返回时已过期则不登记metadata，准备自身阻塞仍靠CLI兜底。`7341231` 补上已知无继承关系对象
的init getter声明回退及真实属性/方法、父子类/协议/未知类/custom-RR回归，并沿原独立与
Foundation预导入头检查。全量静态suite与unsafe层级/擦除返回值guard接入核对通过；未调用
clang或执行原生/设备代码。交付构建需覆盖 `7341231` 及前序修复，尚无对应新deb/报告。

随后 `c9e7eb1` 让注入progress的done/total在转换前拒绝布尔与非整数/越界值，坏快照不污染
已发布状态。单/双映像真实JSON/socket/状态捕获用例已接入原supervisor fixture，只有静态
接入/类型检查顺序核对，全量静态suite通过；原生用例尚未编译执行。后继验收构建须覆盖
该提交，deb/包检查及原机时序结论仍未取得。

`943dbf8` 令timeout finalizer在JSON编码/文件写入前保存超时原因并直接退出124，worker只接受
同码有效失败记录细化已收到的124。`a749d08` 为精确抽取的生产finalizer接入第九类Mac主机
fixture，以五个独立进程/真实目录验证0/70/124及summary/done写入失败；本机只实际执行了
Python文本抽取并核对源码相等，未编译或运行原生用例。全量静态suite通过，内嵌Python增为
7段；验收构建需覆盖 `a749d08`，不得将其接入写成超时/设备竞争已验证。

同一fixture继续抽取真实HDRunInjectedDump，新增29秒及时放行，以及准备结束/启动放行两处
恰好30秒和31秒的五个独立进程场景；模拟时钟但保留真实路径校验、文件和JSON收尾。该组
屏蔽timer回调，避免定时器先退出掩盖生产显式检查缺失；真实watchdog仍由原scheduler用例
覆盖。仅文本抽取/场景与断言/脚本静态复核，未编译执行，不据此证明constructor起算或设备
生命周期时序通过；下一份构建须包含这些回归并归档实际输出。

`53d5190` 将25秒绝对期限延续到summary收尾，七个新增fixture场景检查及时完成，以及返回、
真实JSON编码后、真实summary写盘后恰好到期或过期时改写双方失败状态；原五启动与五收尾
场景保留，共17个。`32e4118` 的取消跨deadline、`b3fadeb` 的长目录分享也已逐模块推送。
本机完成全量静态检查和生产文本抽取一致性核对，没有编译/运行这些Mac用例或UI/设备代码。
下一份验收构建须覆盖 `53d5190`，done写入本身与watchdog的并发发布仍需另行取证。

`475793b` 保留timeout首次JSON失败后备用记录的124和原原因；`6206701` 再检查done真实写盘后
的同一期限，两个新边界使注入收尾fixture总计21个独立场景。`70b17b8` 覆盖CLI长目录的同级
ZIP与.UUID.tmp名称预算，九个样本接入原writer及独立Python CRC/解包检查。三项均仅本地
静态核验，未编译运行Mac用例、writer或实包解压。下一份验收构建须覆盖 `70b17b8` 及其
全部前序修复；done撤下与FrontBoard读取、成功退出与watchdog的并发仍待验证，未合main。

`a58a73d` 将FrontBoard正常收集从“看到done立即强杀”改为已知PID的ESRCH连续一秒；无PID
则要求标记连续一秒且撤标记重置。生产判断函数精确抽取接入既有supervisor fixture，覆盖
live/EPERM/退出/重置/PID0边界，新增第8段Python heredoc。仅静态核验，host与设备均未运行。
下一份验收构建须覆盖该提交；此举减少提前收集，不证明无PID路径或watchdog并发已经闭环。

本机当前没有 Codemagic/Vault 认证入口，API 只读请求为401，公开 GitHub checks/status未提供
可用构建链接；本批没有新 build ID 或 deb，也没有重复触发已成功构建。

`2b9e351` 对齐CLI默认点号输出名的可见性；`c69dbf6` 与 `10c29fc` 补齐两秒收尾回复、
100秒注入回复在poll/进度/正文读取后的期限，新增五个真实socket场景接入原supervisor gate。
`359e233` 对公共头已有typedef/宏增加类位置校验，decoder回退保留协议限定，generator的
真实动态冲突类/子类接入原头文件clang gate。四模块均只取得本机静态证据，新增Mac回归未
编译执行；下一份验收构建须覆盖 `359e233`。仍需对应deb/两报告及原机watchdog复验，未合main。

## 构建证据（历史失败与后续接续记录）

2026-12-17 从远端接入的 DEVLOG 提供了以下后续记录。本机只读审阅提交与记录，未重新运行
构建或设备程序；短 ID 不是完整 build ID，不能据此拼造构建链接或 deb 校验结果。

| 提交 / 短 build ID | 既有记录中的结果 | 接续修复 |
| --- | --- | --- |
| `bc44730` / `6b23a323` | decoder 通过，inspector 8 项失败 | `05ed63a` 规范化映像宿主与 fixture 路径 |
| `05ed63a` / `6b23a57b` | decoder/inspector 通过，ZIP 3 项失败 | `30516cf` 规范化 ZIP 根路径 |
| `fcbcd7a` / `6b23a8ab` | 协议 getter 最后一行位置断言越界 | `006cd6d` 接受紧贴 @end 的完整声明 |
| `ff4a3a6` / `6b23aa64` | 对象属性与丢失类名的 setter 声明冲突 | `bdc19d0` 由对象属性声明 setter |
| `bdc19d0` / `6b23ab52` | 普通 fixture 头通过，NSString hash 与 NSObject 协议类型冲突 | `f41333b` 不重复声明 SDK 根协议属性 |
| `f41333b` / `6b23ac1d` | 头文件检查通过，supervisor 编译被 read 宏污染 | `d7b8ab3` 在重定义 read 前导入 libdispatch |
| `d7b8ab3` / 未记录完整 ID | 已有 deb 真机反馈：系统目录过深导致列表失败，应用 JSON 解码失败 | 后续列表容错、JSON true/false 与兼容解码修复 |
| `d1d291f` / `6b23b018` | 深度行为已改但旧 inspector 断言仍要求失败 | `ab1c697` 更新浅层保留/超深跳过断言 |

这些记录证明后续工作已越过最早的 NSString gate，并有 deb 真机反馈；不据此推断
`f00a14b` 或本轮新增代码已通过所有 gate。原完整失败记录继续保留在下方。最新状态以
supervising agent 提供的对应完整 build ID、终态、日志和产物为准，不重复触发已成功构建。

用户补充的 Codemagic 新账号记录（本机未重新触发）：

| 字段 | 证据 |
| --- | --- |
| App ID | `6b23422182d7103daae30285` |
| Build ID / 链接 | [`6b2342252c1fce39de9bb3d3`](https://codemagic.io/app/6b23422182d7103daae30285/build/6b2342252c1fce39de9bb3d3) |
| 分支 / workflow | `feat/v0.1` / `headerdump-roothide` |
| 提交 | `a9e592fc9e00b48e76459edd6fbcbc081671f37c` |
| 结果 | `Native regressions (Mac host only)` 失败 |
| 已观察到的通过项 | 日志 `Type decoder: passed`，只覆盖该提交的 decoder 程序断言 |
| 首个失败 | `generated.h:146` 的 `struct HDStorageCase2` 使用 NSString 时没有前置声明；`unknown type name 'NSString'`，随后 ownership 被视为非对象 `int *`，共 2 errors |
| 未执行 | 其余 Mac fixture 尚未到达；`Build ipsw`、`Build deb`、`Check package` 均 skipped，无成功 deb/检查报告 |
| 本次修复与复验 | `TypeDecoderTests.m` 先解码/组装全部声明，再取得 `structureHeader`，检查 `@class NSString;` 先于带 ownership 的存储指针。保留原无 Foundation 预导入的 clang `-Werror` gate；本机仅静态核验，下一次构建待排队 |

根因位于 fixture 的类型收集/头部快照顺序；生产 `HDGenerateHeaders` 已在全部类型解码后写公共
Structs 头。本次没有移除 `__unsafe_unretained` 或补 Foundation umbrella 来掩盖缺失前置声明。
单次 `a9e592f` 构建不覆盖后续修复。新接入记录已报告更晚提交越过此 gate，实际日志的
提交对应仍需归档；本轮遵守用户要求，不重触发构建。

必须记录提交 SHA、workflow `headerdump-roothide`、Codemagic build ID/链接、结论、deb 文件名、
SHA-256、`package-check.json`、`host-checks.txt`、失败步骤的完整日志。Mac 回归日志携带提交 SHA、
clang 版本和当前十类 production fixture 的输出，workflow 用 pipefail 保留实际失败状态。
检查通过的 commit 必须覆盖拟合并代码。
仅有 `codemagic.yaml`、GitHub 没有 check run、或 shell/YAML 语法通过都不构成 deb 产出证据。

此前只读查看 GitHub（新账号构建前的历史）：在 `d066174`、`8bceb35` 时 check-runs 返回 0，早期 commit status 接口遇到 API 限流；
`1318115` 的 check-runs 仍为 0，status 返回 pending 但 statuses 为空，分支 GitHub Actions runs 也为 0。
`1542a1b` 的 check-runs 为 0、status pending/statuses 为空，公开 releases 为空。
`2cd2aa5` 的相同三个只读查询仍分别为 0、pending/空 statuses、空 releases。
`6029141` 的复查也为 check-runs=0、status pending/statuses=[]、releases=[]。
这些结果无法说明 Codemagic 是否已经运行，也无法替代该服务的 build 状态。
当时连续三轮无法取得 Codemagic/Vault 入口及构建证据，没有可轮询的 build handle。
由 MATERIALS 指定的 supervising agent 对 feature 最新干净提交触发 workflow 后，
以 build ID、日志和实际产物继续本表验收；不能将重复公开查询视为构建等待或成功。

截至 `24f28af` 的本机静态检查：diff、shell 与 workflow 内嵌脚本语法、Python AST（含 heredoc）、YAML、
plist/entitlements 解析、76 个中英文 UI 键一致/字面量 lookup、文档编码和 README 本地链接均通过。
签名源 plist 的 AppBundles/AppDataContainers 权限一致，打包 verifier 将检查实际签名。
临时上游原始源码的 checked patch
只修改三处预期文本。六类 Mac 主机回归（类型解码、Mach-O、ZIP、头文件生成、supervisor、JSON）
和 Check package 尚未执行，
这些静态结果不证明 Apple 编译成功、头文件语义正确或 deb 可安装。
新增的 opaque 聚合、应用映像枚举边界、SDK 协议/NSZone 和继承信号屏蔽 fixture 也仍待 Mac CI，
没有将新增用例或源码修复记为执行通过。2026-12-17 CST 换机恢复后 fetch 确认功能分支同步，
watch 指出的四份未提交修改已包含在远端 `490023a`，main 未合并。

截至 `166adab` 再次通过完整静态检查：4 Python AST、4 shell/postinst、2 Python heredoc、4 plist、
6 workflow shell/3 artifacts、76 个双语键/格式/字面量 lookup、UIKit/字体、Markdown/README 链接与 diff。
新增 atomic/构造类型依赖、Unicode 协议边界、系统目录错误 fixture 和中文目录名预算均已提交；
Mac 七类回归入口未编译/执行，未取得构建或设备证据，不据源码和静态结果标为通过。

截至 `277c298` 再次通过同范围全量静态检查（4 Python、4 shell/postinst、2 heredoc、4 plist、
6 workflow shell/3 artifacts、78 个双语键及格式/引用、UIKit/字体、Markdown/README 链接和 diff）。
新增加密状态 true/false/unknown 与声明关键字/合法关键字 selector 用例仍由原 Mac 入口执行，
本机未编译或运行；静态检查不证明 Apple 编译、头文件语义、deb 或设备交互通过。

截至 `42707ff` 同范围全量静态检查再次通过，双语键现为 79 个；新增 selector token 子集、
对象协议组恢复、取消发送 EINTR、应用刷新错误 footer、ipsw 候选类型及预览完整读取均已提交。
Mac 七类回归和设备验收仍未运行；没有新的构建 ID/产物证据，不据静态结果关闭验收项。

截至 `e5cbf6c` 同范围全量静态检查通过，内嵌 Python 现为 3 段、双语键仍为 79 个。
本地 runtime 日志隔离捕获/状态写失败断言、category/协议重复属性与同名类/实例属性 fixture
已加入现有 Mac 入口，已导出搜索改为可取消后台过滤；均未编译/执行或上机。
只记录源码/静态证据，构建、包检查和交互验收状态保持待补。

截至 `036044b` 同范围全量静态复核再次通过（4 Python/4 shell/3 heredoc/4 plist、6 workflow
脚本/3 artifacts、79 文案键及格式/引用、UIKit/字体、文档/README 链接和本批 diff）。
协议方法重复/required 优先、系统目录刷新保留与生成头去除 Foundation umbrella 均已提交；
真实 NSString/NSProxy 元数据输出和预导入 Foundation 的应用头检查已接入 Mac 入口，尚未执行。
本机没有编译或运行 Mac/设备程序、没有 package verifier 结果，不据静态复核关闭这些验收项。

截至 `8975d1e` 同范围全量静态检查通过（4 Python/4 shell/3 heredoc/4 plist、6 workflow
脚本/3 artifacts、79 文案键及格式/引用、UIKit/字体、文档/README 链接和本批 diff）。
重复 T/G/S 的首项处理和具体诊断、预览页内读取状态均已提交；新增 Mac generator 用例
仍待执行，页面切换后的错误显示仍待设备验证，不据静态结果关闭验收项。

截至 `a9e592f` 再次通过同范围全量静态检查（workflow 两个触发分支也已核对，双语键仍为 79）。
ZIP 空目录、属性隐式 dealloc getter、已导出总览实时 footer 和 JSON 错误分类均已逐模块推送；
新增 Mac 用例未编译/执行，界面行为未上机，没有 package verifier 或 deb 产出证据，
不据静态检查关闭 CI/设备验收项。

截至 `c23e0e2` 同范围全量静态检查再次通过，新增详情页重试即时加载和对象数组方法参数
ownership 回退已推送。后者补充直接/嵌套/Class/命名对象数组的生成协议，以及真实对象数组
方法的原有 clang 检查入口；均未编译/执行，相关语义与 UI 操作仍待 CI/设备，验收状态不变。

截至 `0d17b25` 同范围全量静态检查通过（4 Python/4 shell/3 heredoc/4 plist、workflow
6 段 shell/工具链/两个分支/3 artifacts、79 双语键/格式/引用、UIKit/字体、8 Markdown/
README 链接与本批 diff）。新增生成头 I/O、文件分享类型检查、supervisor poll 收尾、
后台删除导航、注入失败 errorCode 和 RootHide 加载诊断已逐模块推送。新增 Mac generator/
supervisor/JSON fixture 未编译执行，UI/加载/注入未上机；CI NSString 修复仍待对应新提交
的实际 clang 日志。没有将这些静态检查写成构建、deb/包检查或设备验收通过。

截至 `a3a5a9c` 同范围全量静态检查通过，双语键增至 80 个；新增 category getter
主接口顺序、缺少 runtime 方法的 Class/init 属性 getter、worker 回复 poll 错误与后台
删除失败状态均已逐模块提交/推送。Mac generator/supervisor 回归沿原 clang/执行入口，
本机未编译运行；删除状态未上机。此次只取得源码/静态证据，没有新的 Codemagic
build ID、deb、package-check 或设备结果，不据此关闭原 CI 失败和待验收项。

截至 `b3fa5bb` 同范围全量静态检查再次通过（4 Python/4 shell/3 heredoc/4 plist、workflow
6 段脚本/指定工具链/两个分支/3 artifacts、80 双语键/格式/68 字面量引用、UIKit/字体、
8 Markdown/README 链接和本批 diff）。输出目录/静态准备/FrontBoard 临时文件错误分类、
union ownership 与聚合对象/字段引号边界已逐模块推送。新增真实 struct/union 元数据
及 decoder 边界用例沿原 clang gates，均未编译执行；没有新构建或设备证据，原 CI
NSString fixture 修复与这些增量继续待实际 Mac 日志，不据静态通过关闭验收项。

截至 `98f3ae1` 同范围全量静态检查通过，文案增至 81 个双语键、69 个字面量引用。
协议属性的缺失 Class/init getter、后台分享归档错误与 helper 诊断 read 错误收尾已
逐模块推送。原 Mac generator/supervisor 入口包含真实动态协议/pipe/shell 回归，尚未
编译执行；UI 未上机。静态语法/引用/输出顺序检查不能证明 Apple 编译或设备行为，
没有新 build ID、deb 或包检查结果，原失败修复与新增项目均继续待 CI/设备验收。

截至 `a684437` 再次通过同范围全量静态检查（4 Python/4 shell/3 heredoc/4 plist、workflow
6 段脚本/指定工具链/两个分支/3 artifacts、81 双语键/格式/69 字面量引用、UIKit/字体、
8 Markdown/README 链接及本批 diff）。runtime 会话目录创建/容器清理诊断与显式
cache-only framework executable 名解析已逐模块推送，原 inspector fixture 新断言未
编译执行；依然没有新 CI/设备证据，不将静态检查或新增用例视为构建/导出验收通过。

## 设备取证（待录入）

截至 `2cc84b4`，挂起创建期间取消的 SIGCONT 前检查与 Mac supervisor 独立场景已提交推送。
同范围全量静态检查通过（5 Python、4 shell、3 heredoc、4 plist、6 workflow 脚本/工具链/
分支/3 artifacts、81 双语键/69 个直接引用键/92 次调用、UIKit/字体、8 Markdown/README
链接、7 类原生入口/三份 Overrides、新场景接入/顺序/回收与 diff）。用例使用真实停止的
C/POSIX 子进程但本机没有编译执行该用例；创建期间取消后的零恢复和设备清理仍待实际日志。
没有新增构建请求、deb 或设备验收结论，不据静态通过关闭验收项。

截至 `a2b8981`，本批 runtime 清单/完成状态与 UIKit 名称/快照清理修复已逐模块推送，
再次通过全量静态检查：5 Python AST、4 shell/postinst、3 heredoc、4 plist、6 workflow
脚本/指定工具链/分支/3 artifacts、81 双语键/格式/69 个直接引用键（92 次）、UIKit/字体、
8 Markdown/README 链接、7 类原生入口/三份 host-only Overrides 和本批 diff。
新增 JSON 回归已接入原 production files fixture，未编译执行；UI 改动未上机。
静态顺序/长度/调用链检查不能证明异常 manifest 回归、分享交互、签名或 deb 通过，
对应验收保持待 CI/设备，没有重触发已成功构建。

截至 `037eec9` 再次通过同范围全量静态检查：5 Python AST、4 shell/postinst、3 heredoc、
4 plist/entitlements、6 workflow 脚本/工具链/分支/3 artifacts、81 双语键/格式/69 个直接引用键
（92 次调用）、UIKit/字体、8 Markdown/README 链接、7 类原生入口、三份 host-only Overrides、
四项 ipsw 补丁/指纹接入、app clean/build 先后顺序及本批 diff。新增 FrontBoard 旧 PID 查询期间
取消用例已接入原 Mac launcher gate，未编译执行；app 缓存清理与 ipsw `.h` 目录行为也未构建或
上机。这些结果不证明 Apple 编译、deb 资源/签名或设备行为通过，验收表保留待验证状态。

截至 `fe991ae` 再次通过全量静态 suite，新增指纹脚本后为 5 Python AST；其余保持
4 shell/3 heredoc/4 plist、6 workflow 脚本/工具链/分支/3 artifacts、81 双语键/69 字面量 lookup、
UIKit/字体、8 Markdown/README 链接、7 类原生入口及四项 ipsw 补丁/指纹接入与 diff。
指纹临时文件检查已在本机通过，不涉及构建或 helper 执行。匿名聚合引号边界的新 decoder
用例尚未编译执行；helper 缓存与包检查的实际构建产物对应仍待 CI，不据静态结果关闭验收项。

截至 `95214cd`，已补固定 ipsw 第四项写错误传播补丁、短文件名路径过长边界与 FrontBoard
未提交取消/PID 交接边界。再次通过同范围全量静态 suite（4 Python/4 shell/3 heredoc/4 plist、
6 workflow 脚本/工具链/分支/3 artifacts、81 双语键/69 字面量 lookup、UIKit/字体、8 Markdown/
README 链接、7 类原生入口、四项补丁来源与 diff）；固定上游四份源码补丁实际应用仅改预期位置。
没有 Go 或原生编译/执行、没有新构建请求，新增边界继续待实际 CI/设备日志。给定 panel 色值上的
文字/语法色对比度计算达到 4.5:1；透明合成、动态 UI 与真机截图仍未由本机验收。

截至 `eda5c1d` 与随后用法文档增量，本机再次通过静态 suite：4 Python AST、4 shell/postinst、
3 Python heredoc、4 plist/entitlements、6 workflow 脚本/工具链/两个分支/3 artifacts、81 双语键/
格式/69 字面量引用、UIKit/字体、8 Markdown UTF-8/README 链接、7 类原生 fixture 接入及本批 diff。
已接入的 `fix/inspector-host` 历史 CI/真机记录见上方构建证据表；本批 setter、FrontBoard 取消、
递归变化新增 Mac 用例尚未编译执行，CLI 输出与 UIKit 解码未在设备验证。没有重新触发构建，
本机静态结果不替代对应提交的 host-checks、package-check 与设备验收。

保持目标设备 iPhone14,3、iOS15.1.1、Dopamine RootHide/TrollStore 环境，记录 RootHide 版本。
不要求更新 iOS。至少覆盖系统框架、未加密应用、加密 App Store 应用、带 Framework/appex 的应用。
记录每次完整命令、退出码、stderr、输出 summary、代表性 .h 和实际权限。

实验性 `--decrypt` 单独记录，默认模式不能隐式执行它。历史 panic 和当前 staging 缓解见
DEVLOG/IPSW 文档；不可用代码审查代替内核与设备行为证据。

界面验收需提供四个 Tab、应用详情/选择、进度/取消/部分完成、头文件预览/分享、设置的浅深色
表现；检查大字体换行、Settings 式行高/对齐、中文、VoiceOver、每个可交互控件的反馈。

## 合并规则

逐项补证并修复失败项，功能闭环且 Codemagic 产出完整 deb 并通过 Check package 后，在
`docs/DEVLOG.md` 写明证据、剩余限制及合并理由，再非 force 地合并/推送 main。
未完成项必须保持可见，不将“尚未验证”改写为通过。
