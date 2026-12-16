# Materials for the implementing agent

- Spec: docs/SPEC.md (authoritative). Repo is public/open source (Yahel confirmed 2026-12-16).
- Reference layout/toolchain: MntKit patterns described in SPEC (Makefile, app/, scripts/package-local.sh, codemagic.yaml). If /workspace/work/mntkit-ref is absent on this VM, recreate equivalent structure from SPEC; do not block.
- Build: Codemagic workflow headerdump-roothide (mac_mini_m2, xcode 16.4, brew ldid dpkg go), artifact out/*.deb. Codemagic API token is in Muse Secure Vault (custom.codemagic) — the supervising agent triggers builds; you just push codemagic.yaml and code.
- Push: deploy key ~/.ssh/headerdump-deploy, SSH remote git@github.com:doimty/HeaderDump.git, main branch, never force-push. GIT_SSH_COMMAND="ssh -i ~/.ssh/headerdump-deploy -o IdentitiesOnly=yes".
- Target device: iPhone 14,3 iOS 15.1.1 RootHide+TrollStore. Never suggest iOS update.
- UI: premium native iOS feel is acceptance standard (row height/whitespace/alignment like native Settings), Chinese UI, no SwiftUI, no monospaced fonts, no glass inside UIButton, every control press feedback, do not generate icons (simple gradient+glyph per SPEC is fine as code-drawn asset).
- Header format reference: WABotox repo headers/ (WhatsApp 26.46.74 class-dump output) shows expected .h style.
- Work in small steps: one module per commit, push main, record progress in docs/DEVLOG.md. Omni model has ~100-round single-session limit: write progress to DEVLOG frequently so a fresh session can resume.
- No placeholders/TODO in core paths. Defensive header generation, never crash on odd type encodings.
