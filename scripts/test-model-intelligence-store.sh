#!/bin/bash
# Runs the real store against synthetic private directories; no Keychain or network calls.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --target LimitBarKit --jobs 2
bin="$(swift build --show-bin-path)"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
if [[ -f "$bin/LimitBarKit.o" ]]; then
  includes="$bin"
  objects=("$bin/LimitBarKit.o")
else
  includes="$bin/Modules"
  objects=("$bin"/LimitBarKit.build/*.o)
fi
swiftc -swift-version 6 -D DEBUG -parse-as-library -I "$includes" \
  "${objects[@]}" Companion/Shared/ModelIntelligenceStore.swift \
  tests/model-intelligence-store-regression.swift -o "$scratch/store-tests"
"$scratch/store-tests"
