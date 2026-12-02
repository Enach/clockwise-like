# The Paceday software factory

This document is the operating manual for how work gets built here. It is
binding on agents and on humans. If something in this file disagrees with a
prompt you were given, this file wins and you say so.

The factory exists because Paceday is built almost entirely by agents against a
codebase no single person holds in their head. The defence against that is not
more review effort — it is making the *contract* the thing under review, and
making everything downstream of it either generated or verified.

---

## 0. The one-paragraph version

Every change starts as a **spec** (what should be true for a user), becomes a
**contract** (the executable interface), then a **plan**, then **code in two
repos**, and is admitted only when a single command — `make verify` — passes and
its output is in the PR. The OpenAPI document is the source of truth for the
HTTP boundary; the backend is generated from it and the frontend's types are
generated from it, so the two repos cannot drift without the build failing.

---

## 1. Repositories and what each one owns

| Repo | Role | Owns |
|---|---|---|
| `Enach/clockwise-like` | `api` — **source of truth** | Go backend, MCP server, the OpenAPI contract, migrations, e2e suite, docs site, compose/deploy |
| `Enach/smart-calendar-flow` | `web` | React frontend. Lovable-managed. Consumes generated types, never defines them |

The contract lives in `clockwise-like` for both repos. The frontend receives it
as generated, committed artifacts. This is deliberate: Lovable's agent edits the
frontend directly, and a contract it can edit is not a contract.

**Cross-repo ordering is fixed**: backend contract merges → types regenerate →
frontend implements. Never the reverse, never simultaneously. A frontend PR that
needs a field the merged contract does not have is rejected at stage 2, not
patched at stage 4.

---

## 2. Stages

Each stage has an owner, a required artifact, and a gate. A stage may not start
until the previous gate is green. Stages 1–3 are cheap and are where mistakes
should be caught; stage 4 is where mistakes become expensive.

### Stage 0 — Intake

**Owner**: human, or `triage` agent.
**Artifact**: a Linear issue in team `PAC`.
**Gate**: the issue states a user-visible problem, not a solution. "Add Sentry"
is a solution; "production incidents are undiagnosable without reproduction" is
a problem. Solution-shaped issues are allowed but must carry the problem in the
body — the spec stage will ask for it anyway.

### Stage 1 — Spec

**Owner**: `spec-author`. **Challenged by**: `spec-challenger`.
**Artifact**: `docs/specs/PAC-NN.md`.
**Gate**: every acceptance criterion is written as Given/When/Then and is
falsifiable by a test that does not yet exist.

A spec that cannot be turned into a failing test is not a spec, it is a wish.
The spec names the affected users, the observable behaviour change, what stays
the same, and what the rollback looks like. It does **not** name files, packages
or function signatures — that is the plan's job, and putting it here anchors the
implementation before anyone has argued about the interface.

### Stage 2 — Contract

**Owner**: `contract-author`. **Challenged by**: `contract-challenger`.
**Artifacts**:
- edits to `contracts/openapi/paths/<domain>.yaml` (the fragments)
- regenerated `contracts/openapi/openapi.yaml` (via `make openapi`)
- a feature manifest `contracts/features/PAC-NN.yaml`
- a human-readable `contracts/features/PAC-NN.md` explaining *why* the interface
  is shaped this way, including what was rejected

**Gate**: `make contract` passes, meaning:
1. the fragments assemble with no name collisions and no dangling `$ref`
2. the committed bundle matches a fresh assembly (no drift)
3. no operation this feature touches carries an unresolved `x-uncertain`
4. generated code is in sync in both repos

The challenger's job is adversarial and specific. It must try to answer: what
request does this contract permit that the server should reject? What response
does it permit that the client cannot render? Which existing consumer breaks?
"Looks good" is not a review and is rejected.

### Stage 3 — Plan

**Owner**: `plan-author`.
**Artifact**: `docs/factory/PAC-NN-plan.md`.
**Gate**: the plan lists, per repo, the files to be touched, the tests to be
written *before* the code, the migration and its `.down.sql`, the rollback
procedure, and the `x-uncertain` items it resolves. A plan that says "add tests"
without naming them is rejected.

### Stage 4 — Implement

**Owner**: `backend-implementer`, then `frontend-implementer`.
**Artifact**: one PR per repo.
**Gate**: `make verify` green, output pasted into the PR body.

Tests are written before the implementation. This is not a style preference: the
contract already exists, so a test written first is a direct transcription of it,
while a test written afterwards tends to be a transcription of the code.

### Stage 5 — Verify

**Owner**: `e2e-author` for new journeys; otherwise the implementer.
**Artifact**: the e2e scenario covering the spec's acceptance criteria.
**Gate**: `make e2e` green against the full compose stack.

Contract tests prove the boundary is honoured. E2e proves the feature exists.
Both are required; neither substitutes for the other.

### Stage 6 — Review

**Owner**: `reviewer`.
**Gate**: findings are resolved or explicitly accepted in the PR with a reason.

The reviewer reads the spec and the diff, not the plan — reviewing against the
plan only proves the implementer followed instructions, which the tests already
prove.

### Stage 7 — Release

**Owner**: `release-manager`.
**Gate**: migrations applied to a backed-up database, smoke tests green against
the deployed stack, rollback rehearsed at least in writing.

---

## 3. The gate: `make verify`

There is exactly one entrypoint, in both repos, and it is host-agnostic. Today
it runs on whatever machine the agent is on. Tomorrow it runs on a runner on the
home server with zero changes to any of the targets. That portability is the
whole point of having one entrypoint rather than a CI config.

```
make verify        # everything below, in order, fail-fast
├── make lint      # golangci-lint / eslint
│   └── api: tools/sfguard, new blank-assigned (or `err == nil`-swallowed) storage/auth/calendar errors; baseline grows only with a named PAC issue, reviewer-confirmed
├── make design-check    # frontend only: Impeccable detector, ratcheted
├── make openapi-check   # bundle matches fragments; generated code matches bundle
├── make test      # unit + contract tests
├── make coverage  # >= 75% backend, >= 70% frontend
└── make e2e       # Playwright against docker compose
```

**How CI runs it (api repo).** Locally, `make verify` is the one sequential
command above. GitHub Actions (`.github/workflows/ci.yml`) runs **the same make
targets, as parallel jobs**, not `make verify` itself:

- `lint + openapi-check` runs `make lint` and `make openapi-check`.
- `make test` and `make coverage` are split into one target per suite
  (`make test` = `test-backend test-mcp test-fake-google test-fileserver
  test-nginx test-compose`, `make coverage` = `coverage-backend coverage-mcp`).
  Each suite is a job, or part of one.
- `e2e` runs `make e2e`.
- A final job named **`verify`** passes only if every one of those jobs passed,
  and prints the same summary block. It is the required check: branch
  protection, `release.yml` and the factory scripts look for a check called
  `verify`, and no other job carries that name.

The suite lists are Makefile variables (`TEST_SUITES`, `COVERAGE_SUITES`,
`VERIFY_STEPS`). `scripts/ci_suites_check.py` runs in the lint job. It fails the
gate when the jobs stop running exactly those targets, when one of them is not
behind `verify`, or when `test`, `coverage` or `verify` no longer match the
lists. A new suite therefore goes in the Makefile list *and* in `ci.yml`, or CI
goes red.

Two differences from the local command:

- CI is not fail-fast across suites: every suite runs, and `verify` fails if any
  one failed.
- CI caches downloads, Go compilation, browsers and docker layers. It never
  caches test results (`GOFLAGS=-count=1`). Caches are written on pushes to main
  only; pull requests only read them.

The web repo's gate is unchanged by this.

Where the cross-repo half of `openapi-check` (web generated types against the
api bundle) runs: in full on every PR, against the paired branch; **not** on
pushes to main (CI sets `OPENAPI_CROSS_REPO=skip`, since the two halves of a
contract change merge minutes apart); and in `release.yml` on the exact pair of
main SHAs to publish (`make openapi-check-web`), which does not publish a pair
that fails. A mismatch is a warning while the newer of the last change to
`contracts/openapi/openapi.yaml` (api) and to `src/api/generated` (web) is under
`PAIR_MISMATCH_GRACE_MINUTES` (60) old, the normal gap between paired merges;
unrelated merges do not reset it. Past that, or when a date cannot be read or is
in the future, it fails the release run, which is what notifies the owner.

### Paired branches

CI runs each half of a paired change against the other half: the api PR's
`openapi-check` compares the web branch's generated types with this bundle, and
the web PR's `openapi-check` compares its generated types with the api branch's
bundle. Which branch of the other repo a run uses is decided by
`scripts/ci/pair-branch.sh` (identical in both repos, tested by
`scripts/ci/pair-branch.test.sh` in CI right before it runs), in this order:

1. no `pac-N` in this branch's name → the other repo's `main`;
2. the other repo has a branch with exactly this name (compared
   case-insensitively) → that branch, preferring one with an open PR;
3. the other repo has **exactly one** open PR whose title starts with
   `[PAC-N]` (same N, case-insensitive) → that PR's branch;
4. no such title, and exactly one open PR whose branch name contains `pac-N`
   as a whole token (`pac-12` is not `pac-127`) → that PR's branch;
5. otherwise → the other repo's `main`.

Rules 3 and 4 (PAC-165) are for CodeDen, whose branches
(`codeden/<slug>-<id>`) never carry the same name in both repos. When rule 3 or
4 finds **several** candidates, the step does not guess: it emits a
`::warning::` listing them and uses `main`. Guessing is the PAC-127 hazard: web
`factory/pac-122-b0` was once checked against api `factory/pac-122-obs` (a
sibling batch that merely shared the `pac-N`) and `openapi-check` failed. The
residual risk is a **single** unrelated open PR with the same `pac-N`, which
rules 3 and 4 do pick; so keep **one `[PAC-N]` pair in flight at a time across
both repos**: open no other `[PAC-N]` PR in either repo until both halves of the
current one have merged. That includes batches of one ticket (`-b0`, `-b1`,
`-obs`): with a merged api `-b0` and an open api `-obs`, web `-b0` now pairs with
`-obs`, so run such batches strictly one after the other. A wrong pairing
usually shows up as a red `openapi-check`. The step logs its candidates and its decision (`web ref: …` /
`api ref: …` and why).

**Order of a paired contract change.** Both PRs must be open at the same time
for both CIs to be green: the api PR is red on `openapi-check` while it pairs
with web `main` (old generated types), and the web PR is red while it pairs
with api `main` (old bundle). So:

1. open the api PR (`[PAC-N] …`, contract + backend); its `openapi-check` is
   red until step 2, which is expected;
2. open the web PR (`[PAC-N] …`), with `src/api/generated/` regenerated from
   the api PR's bundle; its CI pairs with the api PR (rule 3) and goes green;
3. re-run the api PR's CI in full (below), which now pairs with the web PR; the
   web session does this right after opening its PR (the api session has
   usually ended by then);
4. merge the api PR first (the contract moves first, §1), then the web PR.
   Merging deletes the api branch and closes its PR, so a later web run pairs
   with api `main`, which now holds the contract.

`merge-when-green.sh` re-runs a run whose paired branch moved or was merged; it
does not notice that a run which paired with `main` now has a PR to pair with,
so step 3 is a manual re-run.

In the api repo the pairing is its own job (`pair web branch`), which
succeeds, so GitHub's **"Re-run failed jobs"** keeps its old output and re-runs
the failed jobs against the old pairing. After the web half is pushed, created,
merged or deleted, use **"Re-run all jobs"** (or push) so the pairing is computed
again; from a shell, `gh run rerun <run-id> -R Enach/clockwise-like` (without
`--failed`), with the run id from `gh run list -R Enach/clockwise-like
--branch <api branch> --workflow ci --limit 1 --json databaseId --jq
'.[0].databaseId'`. In the web repo the pairing is a step of the single `verify` job, so any
re-run computes it again.

**Rules for agents:**

1. You may not open a PR without pasting `make verify` output into the body.
2. You may not claim a check passed that you did not run. "Could not run: Docker
   unavailable" is an acceptable PR note; silence is not.
3. You may not edit a generated file. If a generated file is wrong, the contract
   is wrong — go back to stage 2.
4. You may not add a `//nolint`, `eslint-disable`, `impeccable-disable`,
   `t.Skip` or `test.skip` without a comment naming the issue that will remove
   it. For `impeccable-disable` the frontend gate checks this itself.

### The design gate (frontend)

`make design-check` runs the [Impeccable](https://github.com/pbakaus/impeccable)
detector — deterministic rules for generic AI-generated UI and basic design
quality, no LLM — over `src/` in the web repo, pinned to one version in
`scripts/design-check.mjs`. It ratchets against `.impeccable/baseline.json`
rather than demanding zero findings, so it could land on a frontend that already
had them. It fails on:

- a finding not in the baseline (fingerprint `rule|file|snippet`, line-insensitive);
- an incomplete scan — detector exit 1 is a failure, never a pass;
- an `impeccable-disable` comment with no PAC issue on the line;
- a baseline entry new relative to `origin/main` with no `"issue": "PAC-NN"`.

The last one is the point. Regenerating the baseline (`make design-baseline`) is
how a finding is *accepted*, so accepting one must name who removes it, and the
reviewer sees it in the diff. The gate exists as code rather than as a sentence
in an agent definition because Lovable's agent edits the web repo and reads no
agent definition — the Makefile is the only rule both agents obey.

The gate is the floor, not the review. The judgement half of Impeccable — the
`/impeccable critique` and `/impeccable audit` skill commands — is LLM work and is
used by `frontend-implementer` and `reviewer` (see their definitions), never as
a gate: a gate whose verdict changes between two runs is not a gate.

## 4. What is generated, and from what

| Artifact | Generated from | By | Committed |
|---|---|---|---|
| `contracts/openapi/openapi.yaml` | `contracts/openapi/paths/*.yaml` | `scripts/openapi_assemble.py` | yes |
| `backend/api/gen/*.go` (types + server interfaces) | the bundle | `oapi-codegen` | yes |
| `smart-calendar-flow/src/api/generated/types.ts` | the bundle | `openapi-typescript` | yes |
| `smart-calendar-flow/src/api/generated/schemas.ts` (zod) | the bundle | `typed-openapi --runtime zod` [^1] | yes |
| Swagger UI | the bundle | docs site | no (built) |

Everything generated is committed so that a consumer never needs the generator,
and so that drift is a diff rather than a discovery.

[^1]: This row said `openapi-zod-client` when the factory was written. That tool
    emits a zodios client, which would compete with the hand-written client
    behind `src/api/contract.ts` for the same job; the frontend needs *schemas*
    that sit beside that client, not a second client. `typed-openapi` emits
    standalone zod schemas from the same bundle with no client runtime. The full
    argument, including why `ts-to-zod` was rejected, is in
    `smart-calendar-flow/src/api/generated/README.md`.

### The backend migration to generated code

Existing handlers are hand-written and stay that way until touched. The rule is
**new and modified endpoints use the generated server interface; untouched
endpoints are verified against the contract but not regenerated.** A big-bang
migration of ~119 operations would be a rewrite with no test coverage to catch
what it broke, which is exactly the kind of change this factory exists to
prevent.

Progress is tracked in `contracts/openapi/MIGRATION.md` — every endpoint is
listed as `handwritten` or `generated`, and the count moves in one direction.

## 5. Agents

Each agent is defined in `.claude/agents/`. The definitions are the real
contract; this table is orientation.

| Agent | Stage | Must not |
|---|---|---|
| `spec-author` | 1 | name files, packages or signatures |
| `spec-challenger` | 1 | propose an implementation |
| `contract-author` | 2 | change behaviour not in the spec |
| `contract-challenger` | 2 | approve without naming a specific request/response it tried to break |
| `plan-author` | 3 | write code |
| `backend-implementer` | 4 | touch the frontend repo, or edit the contract |
| `frontend-implementer` | 4 | touch the backend repo, invent an endpoint or field, or edit generated types |
| `e2e-author` | 5 | mock the backend |
| `reviewer` | 6 | approve its own stream's work |
| `release-manager` | 7 | deploy without a database backup |

The separation that matters most is **author ≠ challenger**. An agent that
writes a contract and then reviews it produces a confident, wrong contract. The
challenger runs as a separate agent with the spec but not the author's reasoning.

## 6. Linear topology

One parent issue per feature, one sub-issue per stage, mirroring how PAC-14 ran:

```
PAC-NN            Feature                         (parent, holds the spec link)
├── PAC-NN+1      [spec]      ...
├── PAC-NN+2      [contract]  ...
├── PAC-NN+3      [plan]      ...
├── PAC-NN+4      [backend]   ...
└── PAC-NN+5      [frontend]  ...   blocked by [backend]
```

PR bodies use `Fixes <stage-sub-issue>` and `Part of PAC-NN`. **Never
`Fixes PAC-NN`** on a stage PR — it closes the parent while the feature is half
built, which is how PAC-13 came to be marked Done without the Swagger UI it
demanded ever existing.

## 7. Known debts this factory inherits

The contract was reverse-engineered from a running implementation that had never
been specified. That produced a defect register (`docs/factory/api-audit.md`)
and 22 `x-uncertain` markers. Two standing rules follow:

1. **Touch it, fix it.** A feature that modifies an operation carrying an
   `x-uncertain` or an open audit finding on that operation must resolve it. The
   contract gate enforces this.
2. **The contract describes what is, not what should be.** Where the server does
   something wrong, the contract says so and links the defect. Specifying the
   intended behaviour and leaving the server wrong would make the contract a lie,
   and a lying contract is worse than no contract.

## 8. Where each stage runs

Work on Paceday happens in two kinds of session, and putting a stage in the wrong
one is expensive. This section exists because the factory itself was built in the
wrong one: 74 files were written in a cloud session that could not compile, test
or push any of them, and they had to be delivered as patch files.

| | Environment | Stages |
|---|---|---|
| **Cloud session** | Anthropic's container. Reads GitHub. No repo push, no package registries unless explicitly allowed. No Docker. | 0 intake, 1 spec, 2 contract, 3 plan, 6 review |
| **Local Claude Code** | Your machine, rooted in the repo. Real credentials, real toolchain, `.claude/agents/` loaded, hooks active. | 4 implement, 5 verify, 7 release |

The dividing line is simple: **a stage that must run a command belongs on the
machine that can run it.** Stages 0–3 and 6 produce and read text — a Linear
issue, a spec, a contract, a plan, a review. They need reasoning across both
repos and no toolchain. Stages 4, 5 and 7 must execute `make verify`, `make e2e`,
`git push` and `docker compose`, and a session that cannot run those cannot
honour the gate it is supposed to own.

Two consequences worth stating plainly:

- **Never implement in a cloud session.** Not "implement and note that tests did
  not run" — §3 rule 2 makes the note mandatory, but the note is not the point.
  Code nobody has executed is a proposal wearing a commit's clothes.
- **Before starting any stage, confirm the environment can run its gate.** One
  command (`go build ./...`, `git push --dry-run`) settles it in seconds and is
  far cheaper than discovering it at the end.

### The handoff

The two session types hand off through **artifacts in the repo**, never through
conversation. A spec written in a cloud session is picked up by a local session
because it is a committed file, not because the same context is still loaded.
That is already how the stages work — §2 requires an artifact per stage precisely
so the next stage can start cold.

This is also why the artifact must stand alone. If a spec, contract or plan only
makes sense with a verbal gloss from whoever produced it, it cannot cross the
boundary, and the challenger roles are instructed to treat that as a defect.

## 9. Running the factory from CodeDen

[CodeDen](https://github.com/leonvanzyl/codeden) can host the factory's agent
sessions locally. Each session works in its own worktree of **one** repository,
on a branch CodeDen names `codeden/<slug>-<id>` (the prefix is not
configurable). `.codeden/project.json` in each repo gives the setup commands and
the fast checks a session runs after each turn; the slow gates (database tests,
lint, sfguard, e2e) stay in CI.

CodeDen builds the work from GitHub issues: **one issue = one PR** in that
issue's repo, titled `[PAC-N] …` (the issue's title already starts that way).
Each repo's `CLAUDE.md` ("Working in CodeDen") lists the session rules: read
the other repo only through `gh`, never through a sibling checkout; scratch
files under the git-ignored `.scratch/` of the worktree.

- **Single-repo change.** The `codeden/...` branch is fine: open the PR with
  CodeDen's **Open PR** or `gh pr create`, titled `[PAC-N] …`. If the other
  repo has no open `[PAC-N]` PR, CI pairs with its `main` (§3 "Paired
  branches", rule 5).
- **Paired change (both repos).** Keep CodeDen's `codeden/...` branches (they
  must contain `pac-N`, which they do when the issue title starts with
  `[PAC-N]`); CI finds the other half by its open `[PAC-N]` PR (§3 rule 3),
  not by branch name. Follow §3 "Order of a paired contract change": open the
  api PR, then the web PR with `src/api/generated/` regenerated from the api
  PR's bundle (fetched with `gh`, see the web repo's `CLAUDE.md`), re-run the
  api PR's CI in full, merge api first, then web. Keep one `[PAC-N]` pair in
  flight at a time across both repos.
- **Merging.** From a checkout of the PR's repo:
  `bash scripts/factory/merge-when-green.sh <pr> "<merge record>"`. The script
  is identical in both repos (`scripts/factory/README.md`).
- **Owner decisions** are recorded outside the repositories, on the owner's
  machine; a session that needs one asks the owner rather than guessing (§2
  Stage 0).
