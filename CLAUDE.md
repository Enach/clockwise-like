# Paceday — Claude Code guidance

## Test coverage requirement

**Target: 75–80% test coverage for `backend/` and `mcp/`. Enforced floors today: backend 64%, mcp 75%.**

The floors in the `Makefile` are what the suites actually hold, measured, not the
target. `mcp` is at 84.0% and clears its floor. The backend is at 66.7% once
generated code is excluded (19.6% with it), so its floor is 64% (38% → 39% with PAC-43, → 40% after PAC-64/PAC-65, → 43% after PAC-28/PAC-54/PAC-24, → 49% after PAC-66-B at 49.5%, → 57% after PAC-70 rebased PAC-66-B onto main at 57.7%, → 64% after PAC-73 part 2 at 66.7%) and the gap to the
target is real work rather than a number nobody meets. Generated files
(`backend/api/gen/**`) are excluded from the measurement by
`scripts/coverage-gate.sh`.

Both floors are **ratchets**: raise one when coverage rises, never lower one to turn
a red run green.

### Rules

1. Every new file that contains business logic must have a corresponding `_test.go` file.
2. Before marking any backend or MCP task as done, run the coverage check and confirm the total is at or above the enforced floor, and that your change moved it toward the 75–80% target rather than away. The **full suite** (including integration tests via testcontainers) must be used for the official number — unit-only runs will show lower figures (~45–55%) because storage and auth integration paths are excluded:
   ```bash
   # Backend — full suite (requires Docker for testcontainers)
   cd backend && go test ./... -coverprofile=coverage.out && go tool cover -func=coverage.out | tail -1

   # Backend — unit tests only (fast, no Docker; expect ~45–55%)
   cd backend && go test -short ./engine/... ./auth/... ./domain/... -coverprofile=coverage.out && go tool cover -func=coverage.out | tail -1

   # MCP
   cd mcp && GONOSUMDB='*' GOFLAGS='-mod=mod' go test ./... -coverprofile=coverage.out && go tool cover -func=coverage.out | tail -1
   ```
3. All tests must pass (`go test ./...` exits 0) before committing.
4. If coverage falls below the enforced floor, add unit tests for the lowest-covered packages before committing. Focus on pure logic functions (algorithms, helpers, transformers) — they are cheapest to test and yield the most coverage gain.
5. Do not inflate coverage with trivial tests (testing struct field assignment, `fmt.Sprintf`, etc.). Tests must verify real behavior.
6. Integration tests that require a running database (testcontainers) count toward coverage but must not be the only tests — fast unit tests are required alongside them.

### What counts as business logic (must be tested)

- Engine packages (`engine/`): scheduling algorithms, slot-finding, ICS generation, categorization
- Storage helpers beyond basic CRUD (query logic, data transformations)
- Auth and domain logic (`auth/`, `domain/`)
- API handlers: at least the request-validation and error paths via `httptest`

### What does not require tests

- Pure DB scan/query boilerplate with no branching logic
- `main.go` wiring
- Migration SQL files

## Commit checklist (backend/mcp changes)

Before every commit touching `backend/` or `mcp/`:
- [ ] `go build ./...` passes
- [ ] `golangci-lint run` passes (zero warnings)
- [ ] `go test ./...` passes
- [ ] Total coverage is at or above the floor in the `Makefile` (check with `make coverage`, which excludes generated files — a bare `go tool cover -func` does not)

## Pre-commit hook

The `.githooks/pre-commit` hook enforces build + lint automatically. Coverage is **not** enforced by the hook (testcontainers are slow), but must be verified manually before pushing.

## Working in CodeDen

CodeDen builds Paceday work from GitHub issues (full process: `docs/factory/README.md` §9; merges go through `scripts/factory/merge-when-green.sh`).

- **One issue = one PR in this repo.** The PR title starts with `[PAC-N]`, the `PAC-N` from the issue title (not the GitHub issue number; the api and web issues of a pair carry the same `PAC-N`); keep CodeDen's `codeden/...` branch, which normally carries `pac-N` from the issue title; check with `git branch --show-current`, because CI finds a paired PR only from the `pac-N` in this branch's name.
- **The web repo (`Enach/smart-calendar-flow`) is read only through `gh`**: `gh api repos/Enach/smart-calendar-flow/contents/<path>?ref=<branch>` (add `-H "Accept: application/vnd.github.raw"` for the file itself), `gh pr list -R Enach/smart-calendar-flow --state open --json number,title,headRefName --jq '.[] | select(.title | ascii_downcase | startswith("[pac-N]"))'` (the same match CI uses; `--search "[PAC-N]"` also returns titles that only mention it), `gh pr view <n> -R Enach/smart-calendar-flow`, `gh pr diff <n> -R Enach/smart-calendar-flow`. Never through `../smart-calendar-flow`, `~/paceday/...` or any other path outside this worktree.
- Never read or list `~/.codeden`.
- Scratch files go in `.scratch/` inside the worktree (git-ignored), not `/tmp`.
- **Paired contract change** (this PR changes `contracts/openapi/`, the web issue regenerates its client): CI checks each half against the other repo's open PR titled `[PAC-N]` (`scripts/ci/pair-branch.sh`, §3 "Paired branches"), and both CIs are green only while **both PRs are open at once**:
  1. Open this (api) PR first. Its `openapi-check` is red until the web PR exists, because it compares web `main`'s generated types with the new bundle. That is expected: do not change anything to turn it green.
  2. The web issue's session then opens its `[PAC-N]` PR, regenerated from this PR's bundle; its CI pairs with this PR.
  3. The web session then re-runs this PR's CI in full so it pairs with the web PR (the command is in the web repo's `CLAUDE.md`; not `--failed`: the `pair web branch` job must run again).
  4. Merge this PR first, then the web PR.
  Keep **one `[PAC-N]` pair in flight at a time across both repos**: do not open another `[PAC-N]` PR in either repo until both halves of this one have merged. With two candidates the pairing will not guess and uses `main` (red); with one unrelated candidate it pairs with the wrong PR.
