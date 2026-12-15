# HeaderDump

RootHide（Dopamine RootHide，iOS 15–16，arm64e）用的 Objective-C 头文件导出工具：App 界面 + 命令行 `hdump`，App 只调用 `hdump`。

## 两种模式
- **运行时（classdump）**：系统框架/动态库/共享缓存镜像直接在 hdump 内 dlopen 后用 ObjC runtime 生成头文件；App 主程序、内置 Framework、PlugIns 通过挂起启动目标 + 注入 `libhdumpruntime.dylib` 在进程内导出，所以**加密的 App Store 应用也能导**。
- **ipsw（静态）**：调用内置的 `ipsw class-dump`（blacktop/ipsw，固定版本交叉编译），支持磁盘上的 Mach-O 和 dyld_shared_cache 镜像；加密主程序会提示改用运行时模式。

## 命令行
```
hdump list apps [--json]
hdump list images <bundle-id|path> [--json]
hdump dump --mode runtime|ipsw <target> [-o DIR] [--image NAME] [--zip]
hdump version
```
默认输出到 `/var/mobile/Documents/HeaderDump/<名称>-<模式>/`。stderr 输出 `PROGRESS d/t 项目`、`OK 目录`、`ERR 信息`，方便脚本解析。

## 构建
Codemagic 工作流 `headerdump-roothide`（Xcode clang + swiftc，见 `codemagic.yaml`），本地脚本 `impl/scripts/package-local.sh`。设计说明见 `docs/SPEC.md`、`docs/IPSW.md`。
