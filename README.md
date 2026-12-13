# Agent Skills

个人 Agent Skills 与全局规则仓库。Antigravity 可直接发现 `~/.agents/skills` 中的自定义技能。

## 架构概览

| 文件 | 职责 |
| :--- | :--- |
| `targets.json` | 声明目标工具（`antigravity`、`codex`、`dsh`、`opencode`）的探测路径与 `AGENTS.md` 规则链接配置 |
| `sync.ps1` | 建立 `AGENTS.md` 链接、清理旧版重复技能目录、同步 `agy-fast-io` 与权限规则、配置 OpenCode 后台代理，按需安装 Android CLI 和技能 |
| `install.ps1` | 远程一键引导脚本，负责克隆或更新仓库至 `~/.agents/skills` 并调用 `sync.ps1` |

## 新电脑一键安装 (Windows)

```powershell
irm https://raw.githubusercontent.com/Edmund724/skills/main/install.ps1 | iex
```

默认对 `antigravity` 始终执行；其他目标（如 `codex`、`dsh`、`opencode`）仅在检测到配置目录时执行，不会自动创建。

首次安装和全量同步会检查 Android CLI 与技能。指定 `-Target` 时跳过这两项，`-DryRun` 只预览。已有版本不自动升级。

- 在 PATH 和 `~/AppData/AndroidCLI` 中均找不到 `android.exe` 时，调用 [Google 官方 Windows 用户级安装脚本](https://developer.android.com/cli)，将安装目录加入用户 PATH。已打开的终端可能需要重启。
- 缺少 `~/.agents/skills/android-cli/SKILL.md` 时，执行 [`android init`](https://developer.android.com/tools/agents/android-cli/commands/init)，为检测到的所有 Agent 安装技能。

## 日常同步

```powershell
# 仅执行本地幂等同步
& ~/.agents/skills/sync.ps1

# 拉取最新仓库（含 agy-fast-io）并同步
& ~/.agents/skills/sync.ps1 -Pull

# 只读预览即将发生的变更，不修改任何文件
& ~/.agents/skills/sync.ps1 -DryRun

# 仅同步指定目标
& ~/.agents/skills/sync.ps1 -Target antigravity

# 仅同步 OpenCode（含后台服务代理，默认 http://127.0.0.1:7890）
& ~/.agents/skills/sync.ps1 -Target opencode
& ~/.agents/skills/sync.ps1 -Target opencode -OpenCodeProxy http://127.0.0.1:7890
```
