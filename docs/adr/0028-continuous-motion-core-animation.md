# 0028. Anything that moves continuously is a Core Animation layer animation

- **Status:** Accepted
- **Date:** Nov 2026

## Context

A SwiftUI animation of the equaliser re-rendered the notch every frame and cost 9 % CPU while music played.

## Decision

Continuous motion in the shell (equaliser bars, scrolling titles, `MarqueeText`, the eye-break blink, the progress ring, the water's wave, the lyrics glide and word fill, day icon motion) is a Core Animation layer animation, never a SwiftUI animation. Each restarts only when its inputs in the view model change. Under Reduce Motion they draw still.

## Consequences

- `bench.sh` measures idle only, so check by hand with something playing after touching closed-notch views.
- The lyrics glide in SwiftUI took the `lyrics` bench from 1.50 % to 8.2 %; layers measure 0.3 to 1.25 %.

## Alternatives tried and dropped

- SwiftUI animations: 9 % CPU (equaliser); 1.75 to 8.2 % (lyrics).
