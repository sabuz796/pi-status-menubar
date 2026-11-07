#!/bin/bash
# Local mirror of .github/workflows/ci.yml. Run before opening a PR.
# --docs runs only the state-file schema and README checks (used by CI).
set -euo pipefail
cd "$(dirname "$0")/.."

SWIFT_BUILD=(swift build --scratch-path .build)
SWIFT_TEST=(swift test --scratch-path .build)
if [ -n "${DSH_SESSION_ID:-}" ]; then
  # SwiftPM's own sandbox cannot nest inside the harness sandbox.
  SWIFT_BUILD=(swift build --disable-sandbox --scratch-path .build)
  SWIFT_TEST=(swift test --disable-sandbox --scratch-path .build)
  export TMPDIR="$PWD/.build/tmp"
  export CLANG_MODULE_CACHE_PATH="$PWD/.build/modulecache"
  mkdir -p "$TMPDIR" "$CLANG_MODULE_CACHE_PATH"
fi

docs_checks() {
  local ts_keys swift_keys file
  ts_keys="$(sed -n '/^interface StatusFile {/,/^}/p' extensions/pi-statusbar.ts \
    | sed -n 's/^[[:space:]]*\([A-Za-z_][A-Za-z0-9_]*\):.*/\1/p' | sort -u)"
  swift_keys="$(grep -rho 'o\["[A-Za-z0-9_]*"\]' Sources/PiStatusBarKit \
    | sed 's/o\["//; s/"\]//' | sort -u)"
  # sessionId is the file name; the Session struct receives it as `id`.
  swift_keys="$(printf '%s\n%s\n' "$swift_keys" sessionId | sort -u)"
  if [ "$ts_keys" != "$swift_keys" ]; then
    echo "state-file schema drift between the extension and SessionRules:" >&2
    printf 'extension keys:\n%s\nSwift reads:\n%s\n' "$ts_keys" "$swift_keys" >&2
    return 1
  fi

  for file in Sources/PiStatusBarKit/*.swift; do
    grep -Fq "$(basename "$file")" README.md \
      || { echo "README file map is missing $(basename "$file")" >&2; return 1; }
  done
  echo "docs/schema: ok"
}

if [ "${1:-}" = "--docs" ]; then
  docs_checks
  exit 0
fi

echo "== swift build"
"${SWIFT_BUILD[@]}"
echo "== swift test"
"${SWIFT_TEST[@]}"
if [ ! -d node_modules ]; then
  echo "== npm ci"
  npm ci --no-audit --no-fund
fi
echo "== tsc"
npx tsc --noEmit
echo "== extension tests"
node tests/extension.test.mjs
echo "== shell syntax"
bash -n build.sh
echo "== whitespace"
git diff HEAD --check
docs_checks
echo "check: all passed"
