---
name: implement-spec
description: "自动选取一个 GitHub issue（及关联 spec/sub-issues）并实现为代码，完成后汇报该 issue 摘要与剩余未完成 issues。"
disable-model-invocation: true
---

在当前仓库中自动发现并完成一个主 issue 及其全部 sub-issues（如果用户明确指定了 issue 号或 spec 路径，则直接以指定目标为准）。

## 目标

每次执行聚焦完成**一个顶层 issue 及其名下所有 sub-issues**：在**专用工作分支**上高效实现代码（主仓库干净且空闲时优先复用主工作区，否则自动创建独立 git worktree 隔离执行），整体验证与双轴代码审查通过后合并回 `main` 并清理工作分支（及锁或 worktree），关闭已完成的 sub-issues 与该主 issue，并在结束时向用户汇报本次 issue 的核心内容以及仓库中是否还有其他未完成的 issues。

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
   - 若该主 issue 下没有 sub-issues（或已有 sub-issues 切分过粗），按下方“主控轻量审计与按阶段隔离上下文”原则决定直接实现还是本地拆分为执行子任务，不在 GitHub 上补建临时 sub-issues。

## 核心原则

- **单次聚焦一个主 issue**：一次运行只推进并收尾一个顶层 issue（含其全部 sub-issues），不顺手跨到下一个主 issue，确保分支与交付边界清晰。
- **主控轻量审计与按阶段隔离上下文（缓存复用 vs 上下文控制）**：
  - **主控仅做轻量审计，严禁预读业务源码**：派发实现子 Agent 前，主控只读取主 issue 及 sub-issues 正文与依赖、目录清单及仓库硬约束配置（如 `package.json`、静态依赖图/禁区守卫规则、关键 ADR），据此估算体量、依赖层次与文件边界；字节级产物体积预算留待发版前统一审计，不在单次功能需求阶段前置细扣。**严禁在主上下文里通读各 sub-issue 的业务实现文件或长篇单测**，将主上下文保持在轻量编排区；具体业务代码由实现子 Agent 在各自干净上下文内就地精读。
  - **多 sub-issue / 多阶段必须逐个派发独立子 Agent**：只要存在 `≥ 2` 个未完成 GitHub sub-issues（或本地拆分为 `≥ 2` 个执行子任务），**即使彼此存在强顺序依赖只能串行，也必须按 sub-issue / 阶段逐个派发独立干净上下文的实现子 Agent**（串行阶段复用同一工作目录与分支，无需子 worktree），严禁主控在同一上下文内连续手写多个 sub-issues。
  - **仅单个小体量任务允许单流直通**：仅当当前主 issue 没有多个未完成 sub-issues，且整体预估涉及 `≤ 12` 个源码/测试文件、集中在 1–2 个模块内、强耦合时，才作为单任务在单一执行流内连续推进，以复用 prompt cache 并避免多余的冷启动开销。
  - **单个任务超舒适区时按高内聚边界强制拆分**：当主 issue（无 sub-issues 时）或**任一单个 GitHub sub-issue** 预估涉及 `> 12` 个源码/测试文件、跨 `≥ 3` 个独立子系统，或单次全做会导致单会话上下文显著膨胀（突破 ~200k 触发长上下文延迟跃升或稀释注意力）时，必须在本地拆分为 2–5 个中等粒度的执行子任务（单个子任务控制在 5–12 个核心文件内；例如先落“配置 + 数据模型 + 抓取层”，再落“多条下游消费链路与测试”），并在任务图中标明依赖边与文件写入边界：
    - 同一模块内紧耦合的改动尽量归入同一子任务，让单个子任务足够完整以复用缓存；
    - 涉及共享接口、类型或底层契约时，先收敛前置子任务锁定接口，再并行推进无文件写重叠的下游子任务；存在写重叠或强顺序依赖的改为串行，每个阶段使用独立干净上下文；
    - 若单流运行中上下文已膨胀（如逼近或超过 ~200k）或进入多轮返工期，必须立即提交检查点并将剩余收口交给新上下文子 Agent，不在高延迟长上下文中逐轮试错。
  - **仅本地编排，不污染 GitHub**：自主拆分的子任务仅用于本次执行调度，不在 GitHub 创建临时 sub-issues；完成后统一汇总到对应主 issue（或原大 sub-issue）的关闭评论中。
- **动态前沿高并发**：GitHub sub-issues 或本地拆分的执行子任务构成带有阻塞关系的任务图。只要存在多个已解除阻塞且无文件写重叠的子任务，就尽量通过后台子 Agent 并行推进；任意一个子 Agent 完成并合入工作分支后，立即检查是否解锁了新的子任务并尽快派发，而不是等待整批结束。
- **按需做窄范围共享探索**：仅当最终拆分为 `≥ 3` 个实现子任务且依赖同一块不熟悉的代码模块或外部文档时，才派发只读探索子 Agent（优先使用环境提供的只读探索预设，如 OpenCode 的 `explore`；若当前工具支持按需指定模型，优先选用 flash 类型模型，如 DeepSeek Flash；否则沿用默认或环境预设），将精简锚点笔记（仅含关键文件路径与行号区间、接口签名及架构约束红线，不写长篇综述）写入仓库外临时 markdown 文件作为共享指针；若为单任务直通或仅拆 1–2 个子任务，直接跳过此步，由实现者就地读码，避免双倍探索。
  - **严禁单路通读整张 Epic**：共享探索只收口**跨子任务共享的契约、结构性硬约束与公共入口**，不提前通读各子任务的私有实现细节；若不同子任务分属 `≥ 3` 个低耦合子域，改为按子域并行派发窄范围只读探索，或跳过共享探索由各实现者就地读码。
  - **控上下文与轮次**：探索 prompt 须明确要求先用 `rg -n` 定位符号与行号，再按行号区间仅读签名与关键段落，禁止整文件通读，将探索控制在低轮次与小上下文内交付。
- **轻量上下文交接与子 Agent 执行契约**：派发子 Agent 时使用全新上下文，主要通过指针传递主 issue / sub-issue 编号（或本地子任务目标与文件边界）、调研笔记路径和相关 commit，不要大段重复粘贴已有内容；同时须向每个实现子 Agent 透传以下执行契约：
  - **按锚点批量精读、尽快开工**：对锚点笔记已给出的文件路径与行号区间，同轮批量精读并尽快进入编辑，避免重复宽泛搜索或跨轮单发小读。
  - **早验结构守卫、异常/膨胀即交棒**：涉及静态依赖图或模块禁区守卫的仓库，在完成共享层或首批核心改动后即跑一次构建与结构守卫校验，尽早拦住跨边界误拉重模块；字节级产物体积预算校验与瘦身统一推迟至发版前集中处理，不在每次功能开发后反复微调包体大小。无论在实现阶段还是审查修复/设备验证阶段，只要出现多轮结构性返工、外部运行时/模拟器连续两次基础设施故障（进程启动 ANR、系统服务崩溃、连接丢失或长时间无进展挂起），或单会话上下文逼近 ~200k tokens，均须立即停止盲目重试，保留已编译通过的源码检查点并将阻塞根因回报主控，由主控重置环境或派发新上下文子 Agent 专项收口。
  - **验证命令分层**：将快速静态检查（如 `typecheck` / `lint`）与耗时测试或全量构建分开；迭代修复期间仅运行受影响的快速检查与目标测试套件，待修复稳定后再统一执行 Release 或全量回归构建，避免把所有长短命令串成单条或在未收敛前反复重编全量产物。
- **主工作区按需复用与并发 Worktree 隔离**：通过共享 `.git` 公共目录（`git rev-parse --git-common-dir`）下的原子锁目录 `<git-common-dir>/implement-spec-main.lock/` 协调并发会话：
  - **优先复用主工作区**：仅当主仓库当前在 `main`、工作区完全干净（`git status --porcelain` 为空）且 `mkdir` 原子创建锁目录成功时，才复用主工作区并在锁内记录 `issue`、分支名与启动时间，同时**必须切到专用分支 `feat/issue-<number>` 开发（严禁直接在 `main` 上修改）**，既省去冷构建与依赖重建开销，也不阻塞并发 worktree 会话快进更新 `main`。
  - **并发或非空闲时自动隔离**：任一准入条件不满足（主工作区有未提交改动、不在 `main`、或抢锁失败）时，**严禁触碰主仓库工作区**，改为基于 `main` 在主仓库目录之外创建独立 git worktree 与专用分支（如 `../<repo>-wt-issue-<number>`，分支 `feat/issue-<number>`）。
  - **残留死锁保守兜底**：若锁目录已存在，仅当锁中记录的分支已不存在且主工作区已干净回到 `main` 时，才自动视为过期锁清理并重试抢占；其他无法确认会话是否仍在运行的情况一律按“已占用”处理、直接开独立 worktree，并在最终汇报中提示残留锁路径。
- **并发隔离但不机械化**：主 issue 运行在本次选定的工作目录（复用的主工作区或独立 worktree）与 `feat/issue-<number>` 分支中。若当前只有单个任务或强耦合改动，直接在该工作目录内推进即可；若拆分为串行阶段仅需隔离上下文，可在该工作目录内按阶段依次派发新上下文子 Agent，无需额外创建子 worktree；仅当多个子任务并行修改代码时，才基于主 issue 分支为每个子 Agent 创建独立的子 worktree 与子分支（如 `feat/issue-<number>-sub-<sub_number>` 或 `feat/issue-<number>-task-<k>`），完成后合入主 issue 工作分支并清理子 worktree 与子分支。
- **自然开发与验证**：不强制特定开发流派，按仓库现有代码风格自然实现，并利用项目已有的测试、类型检查或构建脚本验证结果。

## 流程

1. **定位目标**：若用户未指定 issue 号，按上述约定自动选取一个顶层 open issue；若已指定，直接读取该 issue。
2. **轻量解析范围、硬约束与体量审计**：阅读主 issue 及全部 sub-issues，核对仓库现行结构性硬约束（静态依赖图/模块禁区守卫、lint 棘轮规则、关键 ADR 等，不含字节级包体预算微调），梳理任务依赖图与初始可并行执行的任务（已关闭的 sub-issue 跳过）。**主控审计须保持轻量**：仅读 issue、依赖关系、文件目录与构建/约束配置，不在主上下文通读业务实现源码。**无论主 issue 是否已有 GitHub sub-issues**，都须按“主控轻量审计与按阶段隔离上下文”原则逐项估算改动文件数与跨模块程度——若主 issue 未切分，或任一单个 sub-issue 预估超过舒适阈值（`> 12` 文件或跨 `≥ 3` 子系统），在本地拆分为带依赖、文件边界与硬约束契约的执行子任务图。
3. **（可选）窄范围共享探索**：仅当拆分为 `≥ 3` 个实现子任务且存在跨子任务的共享未知信息时，派发只读探索子 Agent（优先使用环境提供的只读探索预设；若需指定模型，优先选用 flash 类型模型，如 DeepSeek Flash；否则沿用默认配置），仅定位共享契约、结构性硬约束与公共入口（多低耦合子域按子域并行或跳过由实现者就地读码，严禁单路通读整张 epic），产出精简锚点笔记保存到仓库外目录。若探索结果显示某既有 GitHub sub-issue 实际改动超限，立即回填并拆分为本地阶段子任务。
4. **准备工作目录与专用分支**：
   - 先检查主工作区是否满足复用条件（当前在 `main` 且 `git status --porcelain` 为空），并尝试在 `<git-common-dir>/implement-spec-main.lock/` 执行原子 `mkdir` 抢锁（若锁已存在且满足过期锁判定条件则清理后重试；否则视为已被占用）。
   - **抢锁成功（主工作区复用模式）**：在锁目录内写入 `meta`（含 `issue`、分支名 `feat/issue-<number>`、启动时间），并在主工作区基于 `main` 切出专用分支（`git switch -c feat/issue-<number> main`）。
   - **未满足条件或抢锁失败（独立 worktree 模式）**：基于 `main` 在主仓库之外创建独立 worktree 与分支（如 `git worktree add -b feat/issue-<number> ../<repo>-wt-issue-<number> main`），严禁修改主仓库工作区。
   - 若自动选题时因并发会话竞争导致目标分支或目录已存在，释放刚申请的主工作区锁（如有）或更新锁元数据，顺延选取下一个未被占用的顶层 open issue。后续步骤 5–6 的所有开发、合并、验证与审查均在本次选定的工作目录内执行。
5. **并发推进、前置守卫与状态同步**：在本次工作目录中按任务图推进当前已解锁的子任务（无写重叠时并行派发，有写重叠或强顺序依赖时按阶段串行派发独立干净上下文的子 Agent，严禁主控在同一上下文里连续手写多个 sub-issues），派发时透传“按锚点批量精读、早验结构守卫、膨胀即交棒、命令分层”执行契约。每当有子 Agent 完成或因上下文膨胀交回中间检查点，将其改动合入本次工作分支（若使用了子 worktree，同步清理对应子 worktree 与子分支）；若为中间检查点，立即派发新上下文子 Agent 专项收口，主协调器不下场承接多轮结构性返工；若整个 GitHub sub-issue 已完成，在 GitHub 上关闭对应 sub-issue（`gh issue close <n> --comment "..."` 附简明实现摘要），若为本地拆分的执行子任务则记录完成摘要待主 issue（或原大 sub-issue）关闭时一并汇总；随后立即派发新解锁的子任务，循环推进直至全部任务完成。若子 Agent 因瞬态错误中断，优先续跑原会话上下文或派发新上下文子 Agent 接管该子 worktree。
6. **整体验证、代码审查与安全合入 `main`**：
   - 在本次工作目录内做一次整体验证——若当前仓库已生成 `verify-*` 技能则调用它实测一遍，没有则跑常规构建、类型检查与单测；确认所有子 worktree 与子分支均已清理。
   - 在本次工作目录内调用 `code-review` 技能审查 `main...HEAD`（以主 issue 及全部 sub-issues 为 Spec 基准，并复用刚完成的验证结果）；对报告中的高/中/低问题做批判性复核与裁决——确认需要修复的在当前工作目录修复、重跑受影响的验证项并交回原审查子 Agent 同会话复审，决定不修复的写明理由后保留。若将审查修复与设备验证委派给子 Agent，同样透传「验证命令分层」与「连续两次环境故障或上下文逼近 ~200k 立即停手交回检查点」的熔断契约。
   - **同步最新 `main` 并解决冲突**：在当前 `feat/issue-<number>` 分支执行 `git merge main`（或 `git rebase main`），若有冲突就在当前工作目录解决并重跑受影响的验证，确保 `feat/issue-<number>` 包含最新 `main` 且可快进合入。
   - **快进合入 `main` 并收尾清理**：
     - **主工作区复用模式**：确认工作区干净后切回 `main`（`git switch main`）并执行 `git merge --ff-only feat/issue-<number>`（若期间其他并发会话推进了 `main` 导致快进失败，切回 `feat/issue-<number>` 重新同步 `main` 并复验后再快进合入）；合入成功后删除工作分支（`git branch -d feat/issue-<number>`）并移除锁目录 `<git-common-dir>/implement-spec-main.lock/`。
     - **独立 worktree 模式**：
       - 若主仓库当前检出 `main` 且工作区干净，在主仓库执行 `git merge --ff-only feat/issue-<number>`；若期间其他并发会话推进了 `main` 导致快进失败，回到独立 worktree 重新同步 `main` 并复验后再快进合入。
       - 若主仓库当前不在 `main`（包括被另一个复用主工作区的会话切到了 `feat/issue-*`），用 `git fetch . feat/issue-<number>:main` 快进更新本地 `main` 引用而不切换主仓库分支。
       - 若主仓库当前检出 `main` 但存在未提交改动，严禁触碰主仓库工作区，保留独立 worktree 与工作分支并向用户报告待手动合入。
       - 确认已合入 `main` 后，先移除独立 worktree（`git worktree remove <worktree_path>`，并清理独立构建缓存目录如有；Windows 上若因长路径导致删除失败，改用 `cmd /c "rmdir /s /q \\?\<worktree绝对路径>"` 清理目录并执行 `git worktree prune`），再删除工作分支（`git branch -d feat/issue-<number>`）。
     - 若遇 `.git/index.lock`（`File exists`）并发锁冲突，短暂重试数次，禁止删锁。
     - 除非用户明确要求保留分支/发起 PR，或因主仓库 `main` 存在脏改动而阻塞，**禁止把已完成改动遗留在工作分支上未合入 `main` 即结束**。
7. **关闭主 issue**：确认改动已合入 `main` 且该主 issue 下所有 sub-issues 均已关闭后，关闭主 issue（`gh issue close <parent> --comment "..."`）。
8. **查询剩余待办并汇报**：再次查询仓库剩余的 open issues（识别顶层 open issues 及各自未完成 sub-issue 情况），向用户输出简洁报告，必须包含：
   - **本次完成的 issue**：`#<number> <title>`，用简明语言概括这个 issue 是关于什么、解决了什么问题。
   - **交付详情**：合入 `main` 的 commit 哈希、执行模式与清理情况（主工作区复用已释放锁，或已清理的 worktree 路径与工作分支名；若因主仓库脏改动保留 worktree 或检测到疑似残留锁，显式列出路径与原因）、完成的 sub-issues 列表（含编号与标题；若采用本地自主拆分，列出各执行子任务摘要）、验证与 `code-review` 审查结果。
   - **剩余未完成 issues**：明确说明仓库里是否还有其他未完成的 issues；若有，列出剩余顶层 open issues 的编号、标题及待办概览，若已全部清零则明确告知。
