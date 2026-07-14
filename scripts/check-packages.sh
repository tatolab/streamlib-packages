#!/usr/bin/env bash
# Copyright (c) 2025 Jonathan Fontanez
# SPDX-License-Identifier: BUSL-1.1
#
# Package-authoring lint gate for streamlib-packages.
#
# Self-contained: grep/awk only, no cargo build, no network. Ports the
# ESSENCE of streamlib's xtask package-scanning checks (the whole xtask is
# not vendored here — only the rules that bind a package author):
#
#   * check-schema-versions      — schema YAMLs must not carry a top-level
#                                  `version:` key (versioning lives at the
#                                  package level in streamlib.yaml).
#   * check-no-reverse-dns       — no legacy reverse-DNS schema literals
#                                  (`com.tatolab.*`, `com.streamlib.*`); the
#                                  wire grammar is `@org/package/Type@version`.
#   * check-no-inventory-submit  — no `inventory::submit!(FactoryRegistration ...)`;
#                                  processors register dynamically at load, never
#                                  via link-time force-link.
#   * package-version-drift      — Cargo.toml `[package].version` must equal the
#                                  package's streamlib.yaml `package.version`.
#   * busl-header                — every Rust source carries the SPDX BUSL-1.1 header.
#
# A grep gate can't do the AST-aware comment/test skipping the Rust xtask does,
# so the reverse-DNS / inventory-submit scans exempt comment lines, test files,
# generated trees, and any file carrying `check-packages:allow-file`. These
# packages are clean today; the gate catches a future reintroduction.
#
# Exit 0 = all gates pass; exit 1 = one or more violations.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PKG_ROOT="$ROOT/packages"
fail=0

note() { printf '  %s\n' "$1"; }
gate_pass() { printf '\xe2\x9c\x93 %s\n' "$1"; }
gate_fail() { printf '\xe2\x9c\x97 %s\n' "$1"; fail=1; }

# Files a scan skips: generated trees, build output, VCS, the gate itself.
is_skipped_path() {
  case "$1" in
    */target/*|*/_generated_/*|*/.git/*|*/node_modules/*) return 0 ;;
    *scripts/check-packages.sh) return 0 ;;
  esac
  grep -qF 'check-packages:allow-file' "$1" 2>/dev/null && return 0
  return 1
}

# ---------------------------------------------------------------------------
# 1. schema-versions: no top-level `version:` key in any schemas/*.{yaml,yml}
# ---------------------------------------------------------------------------
schema_violations=""
while IFS= read -r -d '' f; do
  # A top-level YAML key sits at column 0. `package.version` (nested) and
  # `metadata.version` (indented) are fine; only an unindented `version:` fails.
  if grep -Eq '^version[[:space:]]*:' "$f"; then
    schema_violations+="$f"$'\n'
  fi
done < <(find "$PKG_ROOT" -type f \( -name '*.yaml' -o -name '*.yml' \) -path '*/schemas/*' -print0)
if [ -n "$schema_violations" ]; then
  gate_fail "check-schema-versions: schema YAML carries a top-level \`version:\` key"
  while IFS= read -r v; do [ -n "$v" ] && note "$v"; done <<< "$schema_violations"
else
  gate_pass "check-schema-versions: no schema YAML declares a top-level \`version:\` key"
fi

# ---------------------------------------------------------------------------
# 2. no-reverse-dns: ban `com.tatolab.` / `com.streamlib.` literals
# ---------------------------------------------------------------------------
rdns_hits=""
while IFS= read -r -d '' f; do
  is_skipped_path "$f" && continue
  case "$f" in */tests/*|*_test.rs|*_tests.rs|*/apple/*) continue ;; esac
  # Strip comment lines (# … / // … / /// … / //! …) before matching.
  hit="$(grep -nE 'com\.(tatolab|streamlib)\.' "$f" 2>/dev/null | grep -vE '^[0-9]+:[[:space:]]*(#|//)' || true)"
  [ -n "$hit" ] && rdns_hits+="$f: $hit"$'\n'
done < <(find "$PKG_ROOT" -type f \( -name '*.rs' -o -name '*.yaml' -o -name '*.yml' -o -name '*.toml' -o -name '*.json' -o -name '*.jsonc' \) -print0)
if [ -n "$rdns_hits" ]; then
  gate_fail "check-no-reverse-dns: legacy reverse-DNS schema literal found"
  while IFS= read -r v; do [ -n "$v" ] && note "$v"; done <<< "$rdns_hits"
else
  gate_pass "check-no-reverse-dns: no reverse-DNS schema literals"
fi

# ---------------------------------------------------------------------------
# 3. no-inventory-submit: ban `inventory::submit!(FactoryRegistration ...)`
# ---------------------------------------------------------------------------
inv_hits=""
while IFS= read -r -d '' f; do
  is_skipped_path "$f" && continue
  hit="$(grep -nE 'inventory::submit!\s*\(\s*FactoryRegistration' "$f" 2>/dev/null | grep -vE '^[0-9]+:[[:space:]]*(#|//)' || true)"
  [ -n "$hit" ] && inv_hits+="$f: $hit"$'\n'
done < <(find "$PKG_ROOT" -type f -name '*.rs' -print0)
if [ -n "$inv_hits" ]; then
  gate_fail "check-no-inventory-submit: link-time FactoryRegistration submission found"
  while IFS= read -r v; do [ -n "$v" ] && note "$v"; done <<< "$inv_hits"
else
  gate_pass "check-no-inventory-submit: no link-time FactoryRegistration submissions"
fi

# ---------------------------------------------------------------------------
# 4. package-version-drift: Cargo.toml version == streamlib.yaml package.version
# ---------------------------------------------------------------------------
drift_hits=""
while IFS= read -r -d '' manifest; do
  pdir="$(dirname "$manifest")"
  cargo="$pdir/Cargo.toml"
  [ -f "$cargo" ] || continue  # schemas-only packages have no Cargo.toml
  cargo_ver="$(awk '/^\[package\]/{p=1;next} /^\[/{p=0} p && /^[[:space:]]*version[[:space:]]*=/{gsub(/[",= ]/,"");sub(/^version/,"");print;exit}' "$cargo")"
  yaml_ver="$(awk '/^package:/{p=1;next} /^[^[:space:]]/{p=0} p && /^[[:space:]]+version[[:space:]]*:/{sub(/.*version[[:space:]]*:[[:space:]]*/,"");gsub(/[[:space:]"]/,"");print;exit}' "$manifest")"
  if [ "$cargo_ver" != "$yaml_ver" ]; then
    drift_hits+="$pdir: Cargo.toml=$cargo_ver streamlib.yaml=$yaml_ver"$'\n'
  fi
done < <(find "$PKG_ROOT" -type f -name 'streamlib.yaml' -print0)
if [ -n "$drift_hits" ]; then
  gate_fail "check-package-version-drift: Cargo.toml version != streamlib.yaml package.version"
  while IFS= read -r v; do [ -n "$v" ] && note "$v"; done <<< "$drift_hits"
else
  gate_pass "check-package-version-drift: Cargo.toml versions match streamlib.yaml"
fi

# ---------------------------------------------------------------------------
# 5. busl-header: every Rust source carries the SPDX BUSL-1.1 header
# ---------------------------------------------------------------------------
hdr_hits=""
while IFS= read -r -d '' f; do
  is_skipped_path "$f" && continue
  if ! head -3 "$f" | grep -qF 'SPDX-License-Identifier: BUSL-1.1'; then
    hdr_hits+="$f"$'\n'
  fi
done < <(find "$PKG_ROOT" -type f -name '*.rs' -print0)
if [ -n "$hdr_hits" ]; then
  gate_fail "busl-header: Rust source missing SPDX-License-Identifier: BUSL-1.1"
  while IFS= read -r v; do [ -n "$v" ] && note "$v"; done <<< "$hdr_hits"
else
  gate_pass "busl-header: every Rust source carries the BUSL-1.1 SPDX header"
fi

# ---------------------------------------------------------------------------
echo
if [ "$fail" -ne 0 ]; then
  echo "check-packages: FAILED"
  exit 1
fi
echo "check-packages: all gates passed"
