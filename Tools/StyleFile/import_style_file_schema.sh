#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  import_style_file_schema.sh /path/to/ImmersiveMapCore

Takes the .imstyle schema from a checkout of ImmersiveMapCore, where it is
written (crates/map-style-file/proto), and writes what this engine reads it by:

  Sources/ImmersiveMap/StyleFile/Resources/style_file_schema.json
      the schema's table (map_style_file::schema_json), which the engine
      reads a style file by (StyleFileSchema)
  Sources/ImmersiveMap/StyleFile/Resources/day.imstyle, night.imstyle
      the two style files the engine ships, the day and the night, each
      every setting of the map (ImmersiveMapStyleFile.day, .night)
  Tests/ImmersiveMapTests/StyleFile/Fixtures/example.imstyle, example.json
      the core's example file and its settings in the engine's shape, which
      every port reads to the same settings (StyleFileTests)
  Tests/ImmersiveMapTests/StyleFile/Fixtures/day.json
      the day's settings in the engine's shape, which the day's file is
      read to (StyleFileTests)

Runs the crate's port_files example, so it needs cargo.

A setting added to the schema fails StyleFileSettingsCoverageTests until the
engine takes it (StyleFileGroup+Settings).
USAGE
}

fail() {
  printf 'import_style_file_schema.sh: %s\n' "$1" >&2
  exit 1
}

if [[ $# -ne 1 || "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  [[ $# -eq 1 ]] && exit 0
  exit 1
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repo_root="$(cd "$script_dir/../.." && pwd -P)"
core="$(cd "$1" && pwd -P)"

[[ -d "$core/crates/map-style-file" ]] || fail "no crates/map-style-file in $core"
command -v cargo >/dev/null 2>&1 || fail "cargo not found on PATH"

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

(cd "$core" && cargo run --quiet -p map-style-file --example port_files -- "$work_dir")

for name in schema.json example.imstyle example.json day.json day.imstyle night.imstyle; do
  [[ -s "$work_dir/$name" ]] || fail "the core wrote no $name"
done

cp "$work_dir/schema.json" "$repo_root/Sources/ImmersiveMap/StyleFile/Resources/style_file_schema.json"
cp "$work_dir/day.imstyle" "$work_dir/night.imstyle" "$repo_root/Sources/ImmersiveMap/StyleFile/Resources/"
mkdir -p "$repo_root/Tests/ImmersiveMapTests/StyleFile/Fixtures"
rm -f "$repo_root/Tests/ImmersiveMapTests/StyleFile/Fixtures/defaults.json"
cp "$work_dir/example.imstyle" "$work_dir/example.json" "$work_dir/day.json" "$repo_root/Tests/ImmersiveMapTests/StyleFile/Fixtures/"

printf 'Wrote the schema of %s (%s)\n' "$core" "$(git -C "$core" rev-parse --short HEAD 2>/dev/null || echo 'not a git checkout')"
