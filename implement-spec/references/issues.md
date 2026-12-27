## GitHub Issue 自动发现与查询约定

默认使用 `gh` CLI 操作当前仓库的 GitHub issues；含 `{owner}/{repo}` 占位符的 `gh api` 端点路径统一用单引号包裹，避免 PowerShell 将花括号解析为脚本块：

1. **自动选定一个主 issue**（当用户未指定具体 issue 号时）：
   - 用 `gh issue list --state open --limit 100 --json number,title,labels,body` 获取当前仓库的 open issues。
   - 过滤掉本身属于其他 open issue 的 sub-issue（优先通过原生父子关系判断，如 `gh api 'repos/{owner}/{repo}/issues/<n>/parent'`，兜底检查正文是否包含 `Part of #<parent>` 或 `## Parent` 指向某个 open issue），只保留**顶层 open issues**。
   - 跳过明确标记为等待人工或阻塞的 issue（如含 `needs-human`、`blocked`、`wontfix`、`on-hold` 等标签）。
   - 检查主工作区锁（`<git-common-dir>/implement-spec-main.lock/`）、`git worktree list` 与本地分支 `feat/issue-*`，跳过已被主工作区锁、其他活跃 worktree 或未合并本地分支占用的 issue，避免多个并发会话选中同一个 issue。
   - 从剩余顶层 open issues 中选定 1 个：优先选带 `ready-for-agent` 标签或已有未完成 sub-issues 的 issue；同优先级按编号从小到大（最先创建的）选取。
   - 若没有任何可执行的 open issue，直接向用户报告“当前仓库没有未完成的 open issue”并结束。

2. **拉取主 issue 及其全部 sub-issues 与阻塞关系**：
   - 读取主 issue 完整内容与评论：`gh issue view <parent> --json number,title,body,labels,comments`。
   - 获取该主 issue 下的全部 sub-issues：优先调用 `gh api --paginate 'repos/{owner}/{repo}/issues/<parent>/sub_issues'`；同时兜底检查主 issue 正文 task list（`- [ ] #<n>`）及其他 open issues 正文中引用 `Part of #<parent>` / `## Parent` 的子 issue。
   - 对每个 open sub-issue 读取详情与阻塞边：优先检查 GitHub 原生依赖 `gh api 'repos/{owner}/{repo}/issues/<n>/dependencies/blocked_by'`（或 `issue_dependencies_summary.blocked_by`），兜底解析正文中的 `Blocked by` 段落。已关闭的 sub-issue 视为已完成并自动解除其下游阻塞。
   - 若该主 issue 下没有 sub-issues（或已有 sub-issues 切分过粗），按[拆分与派发](delegation.md)的体量与隔离条件决定直接实现还是本地拆分为执行子任务，不在 GitHub 上补建临时 sub-issues。
