# Materials for the implementing agent

接续来源为 `origin/main` 的材料包；2026-12-16 Yahel 更正分支规则，以下按最新指示更新。

- Spec: `docs/SPEC.md` 为实现规格，README 和 `docs/VALIDATION.md` 记录用法及验收事实。
- Repo: 公开开源仓库，Doimty 维护；自有代码 MIT，README 中文并说明独立非官方身份。
- 基线：已有实现位于 `feat/v0.1`，接续起点 `15f9885`（57 文件、app + CLI + runtime + ipsw）。先通读已有代码，对照 SPEC 补缺口，不从零重写。
- 提交：一模块一提交，使用 `~/.ssh/headerdump-deploy`，非 force-push 到 `feat/v0.1`。远端 `git@github.com:doimty/HeaderDump.git`。`GIT_SSH_COMMAND="ssh -i ~/.ssh/headerdump-deploy -o IdentitiesOnly=yes"`。
- 合 main：功能闭环且 Codemagic 产出 deb 并完成检查后再判断；合并之前在 DEVLOG 写明构建/设备证据、剩余限制和合并理由。
- Reference: SPEC 所列 MntKit `Makefile`、`app/`、`scripts/package-local.sh`、Theme/NavyUI。`/workspace/work/mntkit-ref` 不存在时按 SPEC 复现等价结构，不阻塞。
- Build: Codemagic workflow `headerdump-roothide`，`mac_mini_m2`、Xcode 16.4、brew ldid/dpkg/go，产物 `out/*.deb` 和检查报告。Codemagic token 在 Muse Secure Vault 的 `custom.codemagic`；由 supervising agent 触发构建，实现 agent 推送源码和 workflow。没有 build ID/产物的情况下不能记为成功。
- 本机限制：无 Xcode；遵守 SPEC，不运行构建或设备代码。允许阅读源码、检查脚本/YAML/plist 等静态内容；Mac 主机回归由 CI 执行。
- Target: iPhone14,3、iOS15.1.1、Dopamine RootHide + TrollStore。不要求升级 iOS。
- UI: 高级原生 UIKit，中文和英文回退，Settings 式行高/留白/对齐；无 SwiftUI、无等宽字体、UIButton 内无玻璃层；每个控件有按压/选中反馈。图标沿用代码绘制的渐变 + brace glyph，不使用生成图像。
- Header style: WABotox 仓库 headers/（WhatsApp 26.46.74 class-dump 输出）可作格式参考。防御性解析，核心路径无占位/TODO。
- Progress: 每模块更新 `docs/DEVLOG.md`，接近 100 轮前必须保存可接续状态。验收表不可将未验证项目改写为通过。
- 已知设备历史：直接 spawn 可能 rc=202；FrontBoard + 临时 tweak 已接入；实验性 `--decrypt` 曾涉及 PMAP_CS panic，当前 staging 缓解未证明安全，默认拒绝加密静态输入。保留这些事实，详见 DEVLOG/IPSW。
