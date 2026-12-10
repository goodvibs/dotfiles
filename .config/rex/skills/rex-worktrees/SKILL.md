---
name: rex-worktrees
description: Spin up one or more Rex worktree workspaces from Jira tickets/URLs, branch names, or task descriptions. Resolves local repos, triages multi-ticket grouping (parallel, combined MR, or stacked), audits .worktreeinclude, confirms the plan, and creates worktree + Rex sessions via `rex do worktree_session_create` with optional Agent seeding and model/mode control. Use when the user asks to create Rex worktree workspaces/sessions for Jira issues, branches, or parallel tasks.
---

# Rex Worktrees

Orchestrate creating one or more sibling git worktrees (`<repo>--<slug>`) and their corresponding Rex sessions (`Editor`, `Agent`, `Shell`) via `rex do worktree_session_create`.

## Workflow

Follow these five steps in order. **Never create worktrees, edit `.worktreeinclude`, or spawn Rex sessions until Step 4 is confirmed.**

### Step 1: Resolve Inputs

Accept any mix of Jira URLs/keys, existing or new branch names, and short task descriptions, plus optional overrides (`repo`, `base`, `model`, `mode`, seeding intent).

1. **Fetch Jira metadata** (when Jira URLs or issue keys like `DAI-46460` are given):
   - Use `twg` (or Atlassian MCP as fallback) to fetch summary, description, issue type, parent/epic, and issue links (`blocks`, `is blocked by`, `relates to`).
2. **Discover local source repositories**:
   - Run `ws list --kind repo --json` (returns all discovered source git repositories, excluding linked worktrees and plain directories).
   - Match each ticket/task to its source repository using ticket metadata, repo names, or explicit user instructions. If a repo is ambiguous, ask once before proceeding.
3. **Determine branch name and base ref**:
   - **Existing branch**: If the user asks to work on an existing local or `origin/<branch>` branch, use that exact branch name (do not re-prefix it).
   - **New branch from Jira**: Format as `<type>/<KEY>-<2-4-word-slug>` (lowercase kebab-case slug, 2–4 words so `<repo>--<slug>` stays readable in Rex). Default `<type>` to `feat`; use `fix` for bugs or `chore` for maintenance/infra when clearly indicated.
   - **New branch from description**: Format as `<type>/<2-4-word-slug>`.
   - **Base ref**: Default to `ws worktree add`'s built-in resolution (`origin/HEAD` -> `HEAD`). If the user specifies a custom `--base` ref (e.g. another feature branch or `origin/release`), verify it exists locally via `git -C <repo> rev-parse --verify --quiet <ref>`. If missing, offer to run `git -C <repo> fetch origin` before creating the worktree.

### Step 2: Multi-Ticket Triage (2+ Tickets Only)

Skip this step for a single ticket or explicit branch list.

When given 2 or more tickets, perform a **shallow** triage using ticket metadata, epic/parent relationships, Jira links, and at most a quick top-level repo/directory glance (do **not** do deep codebase implementation research—that belongs in each spawned session's `Agent` tab):

- **Parallel (default)**: Tickets are independent; 1 worktree per ticket.
- **Combined (1 MR)**: Tickets are small, tightly coupled, or clearly touch the same files/interfaces; propose grouping them into one worktree (mentioning all ticket keys in the branch/prompt).
- **Stacked / Sequenced**: Ticket B depends on Ticket A (`blocks` / `is blocked by` or shared prerequisite) but warrants separate MRs; propose spinning up A first or branching B off A's branch.

Present the recommendation clearly in Step 4 and let the user override it.

### Step 3: `.worktreeinclude` Pre-Flight Audit

For each unique source repository in the plan:

1. Check whether `<repo>/.worktreeinclude` exists and read its patterns.
2. Inspect gitignored **config-like** files in `<repo>` (e.g., `.env*`, `*.local.*`, `.mise.local.toml`, `.cursor/`, local credential/config JSON/TOML/YAML) using `git -C <repo> status --ignored --short`.
3. **Exclude** build artifacts, caches, and dependency directories (`node_modules`, `.venv`, `venv`, `target`, `dist`, `build`, `__pycache__`, `.pytest_cache`, `.mypy_cache`, `.ruff_cache`, `.cache`, `*.log`, etc.) unless the user explicitly asks to include them.
4. Note whether `.worktreeinclude` looks complete, is missing specific local config files, or does not exist yet. Do **not** modify `.worktreeinclude` until the user approves in Step 4.

### Step 4: Confirm the Plan

Present a concise summary before making any changes:
- **Topology recommendation** (if 2+ tickets) and brief rationale.
- **Workspaces table**:

```text
Source     | Repo     | Branch                       | Base        | Agent
-----------|----------|------------------------------|-------------|------------------
DAI-46460  | backend  | feat/DAI-46460-short-slug    | origin/HEAD | idle (default)
```

- **`.worktreeinclude` findings**: list any proposed additions per source repo (or note "looks good / no changes needed").
- **Optional overrides**: remind the user they can tweak grouping, branch names, base refs, `.worktreeinclude`, or enable/configure Agent seeding (`model`, `mode`).

Wait for explicit user confirmation before executing Step 5.

### Step 5: Create Workspaces

1. Apply any approved `.worktreeinclude` edits (and `git fetch origin` if approved for missing base refs).
2. For each approved workspace, invoke:

```sh
rex do worktree_session_create \
  repo="<repo-path>" \
  branch="<branch>" \
  [base="<base-ref>"] \
  [agent_model="<model>"] \
  [agent_mode="<plan|ask>"] \
  [agent_prompt="<starter-prompt>"]
```

**Agent seeding rules**:
- **Opt-in by default**: Omit `agent_prompt` and `agent_mode` unless the user asks to seed/kick off the agent.
- **When seeding is enabled**:
  - Default `agent_mode="plan"` unless the user requests normal mode (omit `agent_mode`) or `ask` mode.
  - Omit `agent_model` by default (uses Cursor's auto intelligence); pass `agent_model="<model>"` only when the user specifies a model (globally or per workspace).
  - Write a concise, self-contained `agent_prompt` containing the ticket key(s), URL(s), summary, and any grouping/base context (e.g., *"Review DAI-46460 (<url>): <summary>. Inspect the relevant code and propose a concrete implementation plan."*).
- If `agent_model` is specified without seeding, still pass `agent_model` so the idle `Agent` tab starts on that model.

3. Report the created worktree paths, Rex session labels, and any failures (do not abort remaining items on a single failure; report which succeeded and which failed).
