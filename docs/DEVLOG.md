# DEVLOG
## 0.1.0 (2026-12-15)
- 初版：hdump CLI（list/dump/version，runtime + ipsw 两种模式，setuid root、输出归 mobile）、libhdumpruntime 头文件生成器、HeaderDump.app（应用/系统框架/已导出/设置）、ipsw iOS 交叉编译脚本、Codemagic 工作流。
- 代码由 Codex（jarvisai gpt-6.3-astra → gpt-6-astra）编写，Hark 审查；未编译、未上机。
- 已知问题：据 iPhone14,3（iOS 15.1.1，Dopamine RootHide）实机反馈，导出部分 App Store 应用的运行时头文件时，`posix_spawn` 返回 202，目标进程在导出前被终止。
- 接入 FrontBoard 运行时导出回退：隐藏参数 `--launcher auto|spawn|fbs`（默认 auto），直接启动失败后从应用容器收集导出结果并归属 mobile；补充启动权限及 Codemagic 断言。未编译、未上机验证。
- 根据 4fe2fd8 在 Dopamine RootHide iOS 15.1.1 上的反馈（FrontBoard 可打开 App，但 debug 环境被丢弃），改为临时 tweak-loader 注入：bundle 专属请求经 jbroot() 读取、120 秒过期，共用原导出流程并写入容器 tmp；supervisor 在每次 FBS 任务前清除残留，结束时始终移除请求、dylib 副本和 XML 过滤器，保留复制输出及 mobile 归属处理。runtime 已链接 libroothide，Codemagic 已逐架构检查；本次未构建、未上机。
