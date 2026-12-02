---
name: implement-spec
description: "自动选取一个 GitHub issue（及关联 spec/sub-issues）并实现为代码，完成后汇报该 issue 摘要与剩余未完成 issues。"
disable-model-invocation: true
---

在当前仓库中自动发现并完成一个主 issue 及其全部 sub-issues（如果用户明确指定了 issue 号或 spec 路径，则直接以指定目标为准）。

## 目标

每次执行聚焦完成**一个顶层 issue 及其名下所有 sub-issues**：在单一工作分支上高效实现代码，整体验证与双轴代码审查通过后合并回 `main` 并清理工作分支，关闭已完成的 sub-issues 与该主 issue，并在结束时向用户汇报本次 issue 的核心内容以及仓库中是否还有其他未完成的 issues。

## GitHub Issue 自动发现与查询约定

默认使用 `gh` CLI 操作当前仓库的 GitHub issues：

1. **自动选定一个主 issue**（当用户未指定具体 issue 号时）：
   - 用 `gh issue list --state open --limit 100 --json number,title,labels,body` 获取当前仓库的 open issues。
   - 过滤掉本身属于其他 open issue 的 sub-issue（优先通过原生父子关系判断，如 `gh api repos/{owner}/{repo}/issues/<n>/parent`，兜底检查正文是否包含 `Part of #<parent>` 或 `## Parent` 指向某个 open issue），只保留**顶层 open issues**。
   - 跳过明确标记为等待人工或阻塞的 issue（如含 `needs-human`、`blocked`、`wontfix`、`on-hold` 等标签）。
   - 从剩余顶层 open issues 中选定 1 个：优先选带 `ready-for-agent` 标签或已有未完成 sub-issues 的 issue；同优先级按编号从小到大（最先创建的）选取。
   - 若没有任何可执行的 open issue，直接向用户报告“当前仓库没有未完成的 open issue”并结束。

2. **拉取主 issue 及其全部 sub-issues 与阻塞关系**：
   - 读取主 issue 完整内容与评论：`gh issue view <parent> --json number,title,body,labels,comments`。
   - 获取该主 issue 下的全部 sub-issues：优先调用 `gh api --paginate repos/{owner}/{repo}/issues/<parent>/sub_issues`；同时兜底检查主 issue 正文 task list（`- [ ] #<n>`）及其他 open issues 正文中引用 `Part of #<parent>` / `## Parent` 的子 issue。
   - 对每个 open sub-issue 读取详情与阻塞边：优先检查 GitHub 原生依赖 `gh api repos/{owner}/{repo}/issues/<n>/dependencies/blocked_by`（或 `issue_dependencies_summary.blocked_by`），兜底解析正文中的 `Blocked by` 段落。已关闭的 sub-issue 视为已完成并自动解除其下游阻塞。
   - 若该主 issue 下没有 sub-issues，则将该主 issue 本身作为单个任务直接实现。

## 核心原则

- **单次聚焦一个主 issue**：一次运行只推进并收尾一个顶层 issue（含其全部 sub-issues），不顺手跨到下一个主 issue，确保分支与交付边界清晰。
- **动态前沿高并发**：sub-issues 构成带有阻塞关系的任务图。只要存在多个已解除阻塞的 sub-issues，就尽量通过后台子 Agent 并行推进；任意一个子 Agent 完成并合入工作分支后，立即检查是否解锁了新的 sub-issues 并尽快派发，而不是等待整批结束。
- **按需做共享探索**：仅当多个 sub-issues 依赖同一块不熟悉的代码模块或外部文档时，才先派发一个可选的探索子 Agent，将精简的调研结论（关键文件、接口约定、注意事项）写入仓库外的临时 markdown 文件，作为共享指针提供给后续子 Agent，避免主 Agent 上下文膨胀和重复探索；若任务范围局部且清晰，直接跳过此步。
- **轻量上下文交接**：派发子 Agent 时使用全新上下文，主要通过指针传递主 issue / sub-issue 编号、调研笔记路径和相关 commit，不要大段重复粘贴已有内容。
- **并发隔离但不机械化**：多个子 Agent 并行修改代码时，为每个子 Agent 使用独立的 worktree 和分支，完成后合入主工作分支并清理临时 worktree；若当前只有单个小任务或强耦合改动，也可以直接在工作分支上推进。
- **自然开发与验证**：不强制特定开发流派，按仓库现有代码风格自然实现，并利用项目已有的测试、类型检查或构建脚本验证结果。

## 流程

1. **定位目标**：若用户未指定 issue 号，按上述约定自动选取一个顶层 open issue；若已指定，直接读取该 issue。
2. **解析范围与依赖**：阅读主 issue 及全部 sub-issues，梳理任务依赖图与初始可并行执行的 sub-issues（已关闭的跳过）。
3. **（可选）共享探索**：若有跨 sub-issue 的共享未知信息，派发探索子 Agent 产出精简笔记保存到仓库外目录。
4. **准备分支**：创建（或切换到）本次主 issue 的专用工作分支（如 `feat/issue-<number>`）。
5. **并发推进与状态同步**：并行派发当前所有已解锁的 sub-issues；每当有子 Agent 完成，将其改动合入工作分支、在 GitHub 上关闭对应 sub-issue（`gh issue close <n> --comment "..."` 附简明实现摘要），并立即派发新解锁的 sub-issues，循环推进直至全部 sub-issues 完成。
6. **整体验证、代码审查与合入 `main`**：在工作分支上做一次整体验证——若当前仓库已生成 `verify-*` 技能则调用它实测一遍，没有则跑常规构建、类型检查与单测；清理所有临时 worktree 与子分支；随后调用 `code-review` 技能审查 `main...HEAD`（以主 issue 及全部 sub-issues 为 Spec 基准，并复用刚完成的验证结果），若检出**阻塞项（Blocking）**则在工作分支修复并重跑受影响的验证项；确认无阻塞缺陷后，切换回 `main` 并将工作分支合并进 `main`（若产生冲突则解决冲突并重新验证），合并完成后删除本次工作分支（`git branch -d <branch>`）。除非用户明确要求保留分支或发起 PR，**禁止把已完成改动遗留在工作分支上未合入 `main` 即结束**。
7. **关闭主 issue**：确认改动已合入 `main` 且该主 issue 下所有 sub-issues 均已关闭后，关闭主 issue（`gh issue close <parent> --comment "..."`）。
8. **查询剩余待办并汇报**：再次查询仓库剩余的 open issues（识别顶层 open issues 及各自未完成 sub-issue 情况），向用户输出简洁报告，必须包含：
   - **本次完成的 issue**：`#<number> <title>`，用简明语言概括这个 issue 是关于什么、解决了什么问题。
   - **交付详情**：合入 `main` 的 commit 哈希（及已清理的工作分支名）、完成的 sub-issues 列表（含编号与标题）、验证与 `code-review` 审查结果。
   - **剩余未完成 issues**：明确说明仓库里是否还有其他未完成的 issues；若有，列出剩余顶层 open issues 的编号、标题及待办概览，若已全部清零则明确告知。
