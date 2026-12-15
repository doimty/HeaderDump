# DEVLOG
## 0.1.0 (2026-12-15)
- 初版：hdump CLI（list/dump/version，runtime + ipsw 两种模式，setuid root、输出归 mobile）、libhdumpruntime 头文件生成器、HeaderDump.app（应用/系统框架/已导出/设置）、ipsw iOS 交叉编译脚本、Codemagic 工作流。
- 代码由 Codex（jarvisai gpt-6.3-astra → gpt-6-astra）编写，Hark 审查；未编译、未上机。
- 已知问题：据 iPhone14,3（iOS 15.1.1，Dopamine RootHide）实机反馈，导出部分 App Store 应用的运行时头文件时，`posix_spawn` 返回 202，目标进程在导出前被终止。
