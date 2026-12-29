# 0057. Settings › Agents: one row and one button per agent

- **Status:** Accepted
- **Date:** Dec 2026

## Context

Agents give different things (hooks, status line, login reading, web sign-in, connectors, limits).

## Decision

One row per agent with one button: Connect sets up everything the agent can give, Disconnect takes it all away. An agent connected before limits existed reads Add limits. The Keychain question comes only from a click.

## Consequences

- Confirmed by three persona reviewers.

## Alternatives tried and dropped

- A caption telling the user to Connect again beside a Connect button: harder to follow.
