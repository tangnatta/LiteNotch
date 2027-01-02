# 0060. Saves keep keys a newer version wrote

- **Status:** Accepted
- **Date:** Jan 2027

## Context

serde ignores fields it does not know. An older LiteNotch that loaded a `state.json` written by a newer build saved it back without those fields, so the newer build then showed defaults: data loss on a downgrade or when two builds share a data directory.

## Decision

- Load records exactly the keys serde ignored (`serde_ignored`, one small dtolnay crate), with their values from the file (`store::load_keeping`).
- Save serializes the state and puts each such key back where its parent object is still written and the key is absent (`store::save_keeping`). The current state always wins; arrays are written whole.
- Keys retired by this version and no longer read are listed in `store::RETIRED_KEYS` so they are not carried on.
- The kept keys stay in the runtime; the core never sees them.

## Consequences

- A field removed from a struct must be added to `RETIRED_KEYS`, or it is kept forever.
- Fields inside arrays (e.g. mixer apps, Home tiles) and inside custom `deserialize_with` parsers are still dropped.

## Alternatives considered

- Deep-merging the whole original file under the new state: known keys the state leaves out on purpose (`skip_serializing_if` sections, a pruned wellness day, a cleared history) would come back. Recording only the ignored keys avoids that.
- `#[serde(flatten)] extra: Map` on every struct: touches every struct and breaks `deny`-free defaults elsewhere.
