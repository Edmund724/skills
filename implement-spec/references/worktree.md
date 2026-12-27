# 工作目录与合入

## 选择

`git rev-parse --git-common-dir` 下的 `implement-spec-main.lock/` 协调各会话。仅主工作区在 main、`git status --porcelain` 为空且原子 mkdir 抢锁成功才复用，避免冷构建。锁目录的 meta 记录 issue、分支和启动时间。只有记录的分支已不存在且主工作区已干净回到 main，才可清理过期的工作区锁并重试。否则视为占用，报告疑似残留锁路径。

- 复用时 `git switch -c feat/issue-<number> main`，严禁直接在 main 上开发。
- 其他情况严禁触碰主工作区，在仓库外 `git worktree add -b feat/issue-<number> ../<repo>-wt-issue-<number> main`。
- 自动选题时如分支或目录被抢占，释放自己刚申请的锁或更新元数据，再顺延到下一个未占用的顶层 open issue。
- 串行阶段共用上述工作目录和分支。只在并行写代码时从主 issue 分支为每个实现者建立独立子 worktree、子分支（如 `feat/issue-<number>-sub-<sub_number>` 或 `feat/issue-<number>-task-<k>`）。完成后合入主 issue 分支，按[清理条件](collaboration.md)处理子 worktree 和分支。

## 快进合入

在专用分支 `git merge main` 同步最新 main（获准重写历史时亦可 `git rebase main`）。在工作目录解决本会话冲突，重跑受影响验证。Rebase 涉及未改文件的冲突立即中止并询问。并发推进导致快进失败则返回专用分支重新同步和复验。

- 复用模式确认干净后 `git switch main`，再 `git merge --ff-only feat/issue-<number>`。合入成功才 `git branch -d feat/issue-<number>`，移除自己的工作区锁目录。
- 独立模式下主仓库检出干净 main 时在主仓库快进合并。若检出其他分支，使用 `git fetch . feat/issue-<number>:main` 快进本地 main 引用，不切换主仓库分支。若 main 有未提交改动，禁止触碰，保留 worktree 和分支，报告待手动合入。
- 确认合入后先 `git worktree remove <worktree_path>` 并清理独立缓存，再 `git branch -d feat/issue-<number>`。Windows 长路径清理失败时核实绝对路径与归属，仅在同一 shell 内清理该目录，再 `git worktree prune`。索引锁冲突见全局规则，禁止删锁。
- 除非用户要求保留分支或发起 PR，或主仓库 main 脏改动阻塞，已完成改动须合入 main 才能结束。
