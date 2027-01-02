# LORE

- This repository tracks upstream skills, plugins and MCP servers as Git submodules and maintains their documentation, sync workflows and local Git hooks.
- It is not a distributable plugin; [.agents/skills](.agents/skills/) holds project skills used only to maintain this repository.

## Directory Index

- [upstream](upstream/) — upstream git submodules; MUST NOT modify their content directly; overview in [UPSTREAM.md](upstream/UPSTREAM.md)
- [scripts](scripts/) — repo maintenance and automation scripts; [SCRIPTS.md](scripts/SCRIPTS.md) is the single index
- [.agents/skills](.agents/skills/) — project skills and the shared upstream sync protocol
- [.github/dependabot.yml](.github/dependabot.yml) — daily check for upstream submodule updates

## Maintenance Rules

- When adding, removing, renaming, or materially changing a script under [scripts](scripts/), MUST update [SCRIPTS.md](scripts/SCRIPTS.md) in the same slice; a new script MUST document at least purpose, arguments, behavior, risks or side effects, and a minimal usage example.
- When a script change makes an entry or summary in [README.md](README.md) stale, MUST update README.md in the same slice.

## Branch Rules

- All changes in this public repository MUST be made on `main`. Before editing, MUST check the branch, fetch `origin/main`, fast-forward local `main`, and confirm no unexpected commits or dirty files, including submodule drift. Planned clean switches to `main` do not require another confirmation.
- Machine-specific environment records MUST live in the configured private recording repository, never in this repository or its submodules. MUST follow that repository's agent rules and installed environment-note instructions; MUST NOT copy environment history or machine paths back into public `main`.
- General changes MUST be reviewed, committed and pushed on `main`. MUST inspect all outgoing commits before pushing and finish on `main`.
- A branch mismatch, unexpected change, conflict or failed synchronization, review, commit or push MUST stop the workflow and prompt the user. MUST NOT automatically stash, discard changes, resolve conflicts or force-push.
- [Local hooks](scripts/SCRIPTS.md#git-branch-hooks) allow commits on `main` only. Branch pushes MUST fast-forward the existing `origin/main`. Tags and other non-branch refs are outside this branch check. Hooks can be bypassed and cannot cover server-side actions or prove the origin of copied content.

## Document Structure

- Rules shared by every agent live in [LORE.md](LORE.md); host entry files hold only routing or rules for that host alone.
- `LORE`, `AGENTS`, `CLAUDE`, and `CODEX` MUST each have an English file without suffix and an equivalent Traditional Chinese file with the `_ch` suffix; MUST update both in the same change. Any other agent document MAY add a `_ch` counterpart, and the pair MUST then stay equivalent. A `_ch` file links to `_ch` targets when they exist.
- Agent documents hold only stable rules; MUST NOT write task progress, temporary state, or ongoing migrations into them.
- [README.md](README.md) is a Traditional Chinese human-reader document.
- Project skills live in `.agents/skills/<skill-name>/`; MUST NOT create skill files directly under `.claude/skills`, which is a local link to `.agents/skills`.

## Reading Guide

- [UPSTREAM.md](upstream/UPSTREAM.md) when adding, syncing, or installing an upstream project.
- [SCRIPTS.md](scripts/SCRIPTS.md) when running or changing a script under `scripts/`.
- [Git branch guard](scripts/sd-git-branch-guard.md) when changing branch enforcement or hook installation.
- [sync-all](.agents/skills/sync-all/SKILL.md) when processing Dependabot submodule update PRs.
- [anthropic-skills-sync](.agents/skills/anthropic-skills-sync/SKILL.md) when syncing the `anthropic-skills` upstream.
- [skills-governance](.agents/skills/skills-governance/SKILL.md) when creating, modifying, renaming, or removing a project skill.
