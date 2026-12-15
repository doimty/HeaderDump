# HeaderDump

RootHide（Dopamine RootHide，iOS 15–16，arm64e）用的 Objective-C 头文件导出工具：App 界面 + 命令行 `hdump`，App 只调用 `hdump`。

## 两种模式
- **运行时（classdump）**：系统框架/动态库/共享缓存镜像直接在 hdump 内 dlopen 后用 ObjC runtime 生成头文件；App 主程序、内置 Framework、PlugIns 通过启动目标 + 注入 `libhdumpruntime.dylib` 在进程内导出，所以**加密的 App Store 应用也能导**。
- **ipsw（静态）**：调用内置的 `ipsw class-dump`（blacktop/ipsw，固定版本交叉编译），支持磁盘上的 Mach-O 和 dyld_shared_cache 镜像；加密镜像默认拒绝导出，显式加 `--decrypt` 才由 root supervisor 尝试实验性 FairPlay 解密，无需启动目标。

## 命令行
```
hdump list apps [--json]
hdump list images <bundle-id|path> [--json]
hdump dump --mode runtime|ipsw <target> [-o DIR] [--image NAME] [--zip] [--decrypt]
hdump version
```
默认输出到 `/var/mobile/Documents/HeaderDump/<名称>-<模式>/`。stderr 输出 `PROGRESS d/t 项目`、`OK 目录`、`ERR 信息`，方便脚本解析。

加密的 App Store 应用建议使用 `--mode runtime`。静态导出需手动指定 `--mode ipsw --decrypt`（实验性），并先退出目标应用及扩展；仍提示运行中时可重启 userspace。解密只映射输出目录 `.hdump-decrypted/.stage-<随机值>/<原 .app 或 .appex 目录名>/` 中的新文件，保留原可执行文件名并复制同 bundle 的 `SC_Info`（递归普通文件，不接受符号链接）；缺少该目录会报错。暂存目录归 root、权限 0700，成功或失败后均清理；解密结果归 mobile:mobile、0644。此前直接映射原主程序曾在 iOS 15.1.1 RootHide/PPL 上触发内核 panic，详见 `docs/DEVLOG.md`。

运行时导出默认 `--launcher auto`：先尝试挂起启动，失败后对 App 回退到 FrontBoard；可用 `--launcher spawn|fbs` 指定路径。FrontBoard 使用临时 tweak-loader 过滤器和 bundle 专属请求文件，目标在自己的容器 tmp 内导出，再由 supervisor 复制结果；成功、失败、超时或中断后清理请求和临时 tweak。

## 构建
Codemagic 工作流 `headerdump-roothide`（Xcode clang + swiftc，见 `codemagic.yaml`），本地脚本 `impl/scripts/package-local.sh`。设计说明见 `docs/SPEC.md`、`docs/IPSW.md`。
