# RCCE 与上游的本地开发约定

RCCE 是包含上游功能的扩展版本。上游贡献工作区保持上游身份与发行配置，RCCE 工作区保留自己的更新渠道、签名、日期版本和扩展功能。两者通过明确的合并提交记录来源。

| 工作区 | 分支/跟踪 | 用途 |
| --- | --- | --- |
| `~/文档/Dev/techpie` | `master` → `rcce/master` | 日常 RCCE 开发、运行和本地构建 |
| `~/.codex/worktrees/upstream-dev/techpie` | `codex/upstream-dev` → `origin/master` | 纯上游开发基线；新贡献从此基线创建 `codex/` 分支 |
| `~/.codex/worktrees/pr195-fix/techpie` | `codex/xiaomi-wearables` → `fork/codex/xiaomi-wearables` | 上游 #195 小米穿戴 PR |
| `~/.codex/worktrees/pr196-fix/techpie` | `codex/cover-rear-glance` → `fork/codex/cover-rear-glance` | 上游 #196 外屏/背屏 PR |
| `~/.codex/worktrees/rcce-sync-20261201/techpie` | `codex/rcce-sync-20261201` → `rcce/master` | 本轮集成、回归和构建记录 |

- `origin`：`HeZeBang/TechPie-flutter`；`rcce`：`steven42121/TechPie-RCCE`；`fork`：`steven42121/TechPie-flutter`（上游 PR 的源仓库）。
- 上游修复先进入对应 PR 分支，再由 RCCE 合并这些提交；已合入 `origin/master` 的修复通过祖先关系去重。RCCE 专有发行配置留在 RCCE。
- 同步主目录和上游基线前先检查状态，采用 `git merge --ff-only`；已有未提交代码或用户文件完整保留。历史工作区保留作为来源记录，不自动重写分支。
- Android、Linux 等常规目标使用标准 Flutter；OHOS 目标使用项目脚本选定的 OHOS Flutter。依赖遵循已提交的 lockfile，使用 `flutter pub get --enforce-lockfile`。
- RCCE 版本只在 `pubspec.yaml` 声明；推送 `rcce/master` 后由 Auto CI 创建标签、Release 和构建资产。
