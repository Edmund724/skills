# 并行协作与隔离提交

全局 AGENTS.md 规定授权、隔离、归档与冲突处理条件。

## Worktree

派发方记录独立目录、分支和构建缓存（如 `target`）。核实已合入 `main`，或先提交改动并打 `archive/<worktree名>` 标签后，才可用 `git worktree remove <路径>`、`git branch -D <分支>` 并清理独立缓存。存在冲突或待裁决时保留并报告路径和原因。

## GitHub

非 TTY 下 `gh issue view` 或 `gh pr view` 仅带 `--comments` 也可能 exit 0 且无输出。按需选择字段或用 `gh api`。

```sh
gh issue view <n> --json number,title,body,labels,comments
gh pr view <n> --json number,title,body,labels,comments,files
```

## 隔离提交

先用 `git status` 归属路径。新文件用 `git add -N <new_paths>` 登记，独占路径用 `git commit --only -m "<说明>" -- <path1> <path2>` 提交，不改变其他路径的暂存内容。

混改文件另行处理。仅在 `git diff --cached --name-only` 为空、改动块独立时用 `git apply --cached` 仅暂存本会话的块，核对暂存差异后提交暂存区。不能隔离就跳过该文件并说明原因。
