#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  import_text_atlases.sh /path/to/ImmersiveMapCore

Takes the text atlases from a checkout of ImmersiveMapCore, where they are
baked (crates/map-assets/labels), and writes them into
Sources/ImmersiveMapBakedText/Resources:

  atlas.json, atlas_thin.json   the glyph metrics, copied as they are
  atlas.bgra, atlas_thin.bgra   the pixels of atlas.webp and atlas_thin.webp

A .bgra file is the atlas as it goes to the GPU: BGRA8, straight alpha, the
top row first, width * height * 4 bytes with no header (the JSON carries the
dimensions). The core's WebP holds the same pixels as RGBA, so the conversion
is a lossless decode and a swap of the red and blue channels.

Needs dwebp (brew install webp) and python3.

TextAtlasRawResourceTests checks the result against the digests in the core's
crates/map-assets/labels/README.md, so a new bake changes that test's values
together with the files written here.
EOF
}

fail() {
  printf 'import_text_atlases.sh: %s\n' "$1" >&2
  exit 1
}

if [[ $# -ne 1 || "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  [[ $# -eq 1 ]] && exit 0
  exit 1
fi

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
repo_root="$(cd "$script_dir/../.." && pwd -P)"
output_dir="$repo_root/Sources/ImmersiveMapBakedText/Resources"
labels_dir="$1/crates/map-assets/labels"

[[ -d "$labels_dir" ]] || fail "no crates/map-assets/labels in $1"
[[ -d "$output_dir" ]] || fail "missing output directory: $output_dir"
command -v dwebp >/dev/null 2>&1 || fail "dwebp not found on PATH (brew install webp)"
command -v python3 >/dev/null 2>&1 || fail "python3 not found on PATH"

work_dir="$(mktemp -d)"
trap 'rm -rf "$work_dir"' EXIT

for name in atlas atlas_thin; do
  [[ -s "$labels_dir/$name.webp" ]] || fail "missing $labels_dir/$name.webp"
  [[ -s "$labels_dir/$name.json" ]] || fail "missing $labels_dir/$name.json"

  # PAM is a short text header and then the RGBA pixels, the top row first.
  dwebp -quiet "$labels_dir/$name.webp" -pam -o "$work_dir/$name.pam"

  python3 -I - "$work_dir/$name.pam" "$work_dir/$name.bgra" <<'EOF'
import sys

source, destination = sys.argv[1], sys.argv[2]
with open(source, "rb") as file:
    pam = file.read()

end = pam.index(b"ENDHDR\n") + len(b"ENDHDR\n")
header = dict(line.split(None, 1) for line in pam[:end].decode().splitlines()[1:-1])
width, height = int(header["WIDTH"]), int(header["HEIGHT"])
if header["DEPTH"] != "4" or header["MAXVAL"] != "255" or header["TUPLTYPE"] != "RGB_ALPHA":
    sys.exit("the atlas did not decode to 8-bit RGBA")

rgba = pam[end:]
if len(rgba) != width * height * 4:
    sys.exit("the decoded atlas is not width * height * 4 bytes")

bgra = bytearray(rgba)
bgra[0::4] = rgba[2::4]
bgra[2::4] = rgba[0::4]
with open(destination, "wb") as file:
    file.write(bgra)
EOF

  cp "$work_dir/$name.bgra" "$output_dir/$name.bgra"
  cp "$labels_dir/$name.json" "$output_dir/$name.json"
  printf 'Wrote %s.bgra and %s.json\n' "$name" "$name"
done
