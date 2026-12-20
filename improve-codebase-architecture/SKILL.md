---
name: improve-codebase-architecture
description: Scan a codebase for deepening opportunities and refactor them via subagents, asking only on UX or high-impact changes.
disable-model-invocation: true
---

# Improve Codebase Architecture

Surface architectural friction and execute **deepening refactors** to improve leverage, locality, and testability. Keep refactors structural. Preserve business rules and observable behaviour, and track any explicitly approved behaviour changes separately.

Ground every assessment and refactor in the codebase's exported types and shared design language:

- Call the Skill tool with `codebase-design` (and read its `DEEPENING.md` reference) for the architecture vocabulary (**module**, **interface**, **depth**, **seam**, **adapter**, **leverage**, **locality**), dependency categories, seam discipline, and replace-don't-layer testing. Use these terms exactly rather than drifting into "component," "service," "API," or "boundary."
- Align seam and interface names with existing exported types and module symbols, and read `docs/adr/` (if present) for settled decisions that refactors must respect.

## Process

### 1. Explore

**Scope before you scan (YAGNI).** Deepening pays off most where code keeps changing, with a bounded fallback so repeated runs do not stall on the same files or miss structural debt:

- **Explicit target**: If the user named a target (a module, subsystem, or pain point), scope directly to that area.
- **Pass 1 — Recent hot spots**: Otherwise, bound the history window instead of scanning unbounded history:
  - Prefer commits since the latest version tag (`<last-tag>..HEAD` via `git describe --tags --abbrev=0`).
  - Fall back to the last 5 days (`git log --since="5 days ago"`) if the repo has no tags, `<last-tag>..HEAD` is empty, or the latest tag is too old/broad to isolate current work (e.g., older than 14 days).
  - Rank hot spots by feature and bug-fix churn, excluding pure refactoring/deepening commits and deprioritizing modules already deepened in this window unless new non-refactor churn appeared afterward.
- **Pass 2 — Cold-spot structural debt (fallback)**: Only when Pass 1 finds no clear hot spots or no hot-spot candidate clears the deletion test, scan low-churn areas for high-leverage structural debt—specifically high fan-in shared modules with shallow/leaky interfaces, tightly coupled small-module clusters, or untested/awkward-to-test core behaviour. Skip stable, isolated cold code with low fan-in and low friction.

Read any existing ADRs covering the target area, then spawn an **exploration subagent** to walk the scoped code and locate genuine friction:

- Understanding one concept requires bouncing across many small modules
- **Shallow** modules whose interface is nearly as complex as their implementation
- Pure functions extracted for testability while real bugs hide in caller orchestration (poor **locality**)
- Tightly-coupled modules leaking internal details across seams
- Behaviour that is untested or awkward to test through its current interface

Filter suspects with the **deletion test**: keep only candidates where merging or reshaping genuinely concentrates complexity rather than shifting it around. For each worthwhile candidate, record the involved files, dependency category (per `DEEPENING.md`), target seam and interface shape, and triage bucket (`auto-execute` vs. `escalate`). If neither Pass 1 nor the Pass 2 fallback clears the bar (or an explicit target yields no worthwhile candidates), state that concisely and stop.

### 2. Triage: dispatch vs. ask

Act directly from triage instead of generating a standalone or HTML report. Partition worthwhile candidates into two buckets and advance them **in parallel** (never block `auto-execute` work on `escalate` answers):

- **Auto-execute**: Purely internal module deepening that preserves user experience and externally observable behaviour, honours existing ADRs, keeps core cross-subsystem public contracts intact, and introduces no new external dependencies. Immediately dispatch **implementer subagents** (Step 3) and briefly note in chat what is running.
- **Escalate**: Any candidate that changes user experience or external behaviour (UI, CLI, public API/config contracts), contradicts an existing ADR (surface only when the friction genuinely justifies reopening it), alters a core public contract shared across major subsystems, or adds a new external dependency. Ask the user concisely in chat—listing files, friction, proposed change, why it requires a decision, and your recommendation—and wait for approval before implementing those items.
  - If an approved high-impact candidate has non-obvious interface trade-offs, use `codebase-design`'s `DESIGN-IT-TWICE.md` pattern before coding.

### 3. Refactor via implementer subagents

Dispatch **implementer subagents** for all `auto-execute` candidates (and any `escalate` candidates once approved):

- Run sequentially when candidates touch overlapping files; run in parallel in isolated `git worktree` branches when candidates touch disjoint areas.
- Brief each subagent with compact context pointers (target files, relevant existing ADRs, `codebase-design` + `DEEPENING.md`, and the target seam/interface):
  - Before editing, establish a baseline through the affected interface. Run relevant checks and record expected outcomes and any existing failures. Where coverage is thin, capture a reproducible example of the behaviour at risk.
  - Deepen the module behind a small interface named after the codebase's canonical types and domain symbols.
  - Apply `DEEPENING.md` seam discipline (only introduce a port when at least two adapters are justified) and **replace, don't layer** tests: test observable behaviour through the deepened interface, delete obsolete shallow tests, and remove orphaned code.
  - Run relevant tests, typechecks, and builds. Resolve any new failures and rerun the checks before integration. Return the baseline, commands, and results for the integration review.

### 4. Integrate and recheck behaviour

- Merge completed worktree branches back into the working branch. As the lead agent, independently review the full combined diff against the baseline. Trace affected callers and check that replacement tests still cover the original behaviour.
- Rerun the relevant checks and examples on the integrated code. Compare outputs, errors, and side effects for the same inputs, including affected edge cases. Fix unintended differences and repeat the review before declaring completion.
- Clean up every temporary worktree (`git worktree remove`), temporary branch (`git branch -D`, or tag `archive/<worktree>` first if unmerged without conflict resolution), and isolated build caches; explicitly report any worktree retained due to unresolved conflicts.

### 5. Summarise the outcome

In the final reply, briefly explain what changed in each module, which structural problem it addressed, and how tests changed. Include the scan scope and any pending decisions. State whether the verified behaviour matched the baseline, cite the checks and results, and flag any unverified paths or unresolved differences. List approved behaviour changes separately.
