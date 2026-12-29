# 0056. Agents › Usage shows one period at a time

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Showing now, 7 days and 30 days together felt crowded to all five persona reviewers.

## Decision

A Now | 7 days | 30 days switch shows one section. 7 and 30 days are one view: a line with tokens and an estimated cost, a bar a day by cost, then one Projects | Models list. Cost is tokens times API list prices, an estimate.

## Consequences

- Per-session lists were not built: the project and model lists already say where the use went.

## Alternatives tried and dropped

- Both side by side: too crowded.
- Three stacked switches and repeated totals: the owner found them confusing.
- A cost-per-1M-tokens column: two of five reviewers did not understand it.
