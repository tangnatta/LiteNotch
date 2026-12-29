# 0031. Answer questions and approve plans with `updatedInput`

- **Status:** Accepted
- **Date:** Nov 2026

## Context

Claude Code's hooks reference says a bare "allow" is not sufficient for `AskUserQuestion` or `ExitPlanMode`. Questions are often long, which would make them `truncated`.

## Decision

Questions are answered from a form that shows every question and option in full; the CLI prints `allow` with `updatedInput` = the original input plus `answers`. A long question set is the one exception to the truncation rule. For `ExitPlanMode`, Allow sends the tool's own input back as `updatedInput`; no `setMode` is sent. Codex never gets an `updatedInput` (it fails closed on it).

## Consequences

- Verified against a live Claude Code (Nov 2026) for questions. Plans: not yet run live.
- A long plan is `truncated`, so only Answer in Terminal is offered for it.

## Alternatives tried and dropped

- Refusing a truncated question set (0.2.8 audit): broke real questions.
- A bare allow for plans: an approved plan was never implemented (reported Dec 2026).
