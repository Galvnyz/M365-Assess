# 0014 — An accepted risk matches the exact value unless the assessor accepts it by result

- **Status:** Accepted
- **Date:** 2026-12-22

## Context

An accepted risk was matched on the base CheckId, the exact `Setting` text and the exact `CurrentValue`. About one in five results puts a count or a list in `CurrentValue` ("3/5 domains, missing: ..."), so any change to the tenant brought the finding back and consultants re-entered the same decisions every quarter. Rewording a `Setting` in a release also orphaned every decision for that check, with nothing in the log to say so (#1104).

Matching loosely has the opposite risk: an exception approved for 3 accounts quietly covers 50.

## Decision

- The assessor chooses per risk. `match: ExactValue` stays the default. `match: SameResult` keeps the risk accepted while the status is no worse than `observedStatus`.
- A `SameResult` risk must be renewed within 12 months (366 days). Files that exceed this are rejected.
- The report always shows the value from when the risk was accepted next to the value now, including while the decision is active.
- Approving again reopens the form with the earlier details filled in. It is never one click, because it creates a new sign-off under someone's name.
- Shipped CheckId and `Setting` names are a contract. `controls/setting-renames.json` maps old names to new ones when a decisions file or a baseline is read. `tests/Behavior/Setting-Rename-Guard.Tests.ps1` fails when a shipped name disappears without an entry.
- The decisions schema becomes 1.1. Version 1.0 files are read as `ExactValue`.

## Consequences

**Positive**

- Quarterly runs keep decisions about known gaps, and exact exceptions still surface every change.
- Plain-language passes over check names no longer cost anyone their audit record.

**Negative**

- A risk accepted by result can cover accounts or domains nobody reviewed. The default, the yearly renewal and the side-by-side values limit this but do not remove it.
- Files written by this release cannot be read by earlier ones.
- Each PR that adds or renames a `Setting` updates the recorded list of names. Names built entirely at run time are not covered by the guard.

## Alternatives considered

- **Exact value only, with faster re-approval.** Safest, but every tenant change still creates work for every accepted count.
- **By result for every accepted risk.** Least work, but new exposure would stay hidden by default.
- **A stable key per setting in the registry.** Covers renames without a map, but needs a new field at about 480 call sites and in CheckID upstream, and existing decision files would still need a map to reach the keys.
- **Strip numbers before comparing values.** Cannot tell a harmless count from a meaningful one, and hides both.

---

## See also

- [`../../src/M365-Assess/Common/AssessmentDecisions.ps1`](../../src/M365-Assess/Common/AssessmentDecisions.ps1) — matching and rename logic
- [`../user/ASSESSOR-DECISIONS.md`](../user/ASSESSOR-DECISIONS.md) — how assessors use it
- [`0010-baseline-diff-key-strategy.md`](0010-baseline-diff-key-strategy.md) — how findings, not decisions, are matched between runs
- [`README.md`](README.md) — back to the ADR index
