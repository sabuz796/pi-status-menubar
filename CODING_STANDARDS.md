# Coding standards

Review rules for this repo. Mechanical checks live in `scripts/check.sh`; these
are the judgement calls a reviewer still has to make.

## Untrusted state files

Treat every value in `~/.pi/statusbar/state.d/*.json` as untrusted at the parse
boundary. Validate clocks and pids before they become `Int` or `Int32`; a corrupt
number must not trap, wrap, or pin a ghost session.

## Readers follow the source, not the cache

A pure reader recomputes from the file. `Session.eff` is a display cache;
`SessionReading.read` must not trust it. When a value is derived on one tick and
reused on the next, add a second-tick test.

## One state vocabulary

The states are idle, thinking, tool, permission and done, normalized in one place.
A new state updates the extension, `SessionReading` and the docs together.

## Every protocol field has a reader

Before adding a key to the extension's `StatusFile`, name the code that reads it.
Write-only fields are removed, not kept "for later". `scripts/check.sh --docs`
compares the two sides.

## Tests

Assert literal expected values, not just "did not crash". A test that still passes
when the function returns a default or empty value is not a test. Cover the
failure path: reaped, missing, unreadable.

## Docs

Adding a top-level `Sources/PiStatusBarKit/*.swift` file updates the README file
map; `scripts/check.sh --docs` enforces it. `GLOSSARY.md` owns the domain terms.
