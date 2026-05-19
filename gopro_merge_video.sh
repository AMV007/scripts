#!/usr/bin/env bash

: '
  Merge split GoPro chapter files into a single MP4 per recording.

  How detection works
  - Files are scanned in the target directory using these patterns:
    GX*.MP4 GH*.MP4 GP*.MP4 GOPR*.MP4
  - Files are grouped by recording id (last 4 digits in the filename).
    Example: GX010123.MP4 + GX020123.MP4 + GX030123.MP4 belong to one group.
  - Each group is version-sorted (sort -V) so chapters are merged in order.
  - Groups with only one file are skipped.

  Merge method
  - Uses ffmpeg concat demuxer with stream copy (-c copy), no re-encoding.
  - Output filename is based on the first segment name.
    Example: first segment GX010123.MP4 -> output merged/GX010123.MP4

  Arguments
  1) DIR          Source directory (default: current directory)
  2) OUT_DIR      Output directory  (default: merged)
  3) MIN_SIZE_GB  Minimum first-segment size in GB (default: 0)
                  0 disables size filter.

  Notes
  - After successful merges, the script prints an rm command to remove only
    source files that were actually merged.
  - Original files are NOT deleted automatically.

  Examples
  - Merge in current directory into ./merged:
      gopro_merge_video
  - Merge from /data/gopro into /data/gopro/out:
      gopro_merge_video /data/gopro /data/gopro/out
  - Merge with size filter (skip groups with first segment < 2 GB):
      gopro_merge_video . merged 2
'
set -euo pipefail

DIR="${1:-.}"
OUT_DIR="${2:-merged}"
# 3rd argument: minimum size of the first segment in GB.
# 0 (default) disables the size filter.
MIN_SIZE_GB="${3:-0}"

mkdir -p "$OUT_DIR"
cd "$DIR"

shopt -s nullglob nocaseglob

declare -A groups
declare -a merged_sources

# 1. Group files by GoPro id (last 4 digits)
# Supports modern (GX/GH) and some older (GP/GOPR) filename patterns.
for f in GX*.MP4 GH*.MP4 GP*.MP4 GOPR*.MP4; do
  [[ -f "$f" ]] || continue

  id="${f:4:4}"     # GX011199 -> 1199

  # One group = one recording (id), with chapters 01/02/03... inside.
  key="${id}"
  groups["$key"]+="$f "
done

# 2. Process groups
for key in "${!groups[@]}"; do
  files=(${groups[$key]})

  # Sort segments
  IFS=$'\n' files=($(printf "%s\n" "${files[@]}" | sort -V))
  unset IFS

  # Skip if there is no continuation
  if [ "${#files[@]}" -lt 2 ]; then
    continue
  fi

  first="${files[0]}"
  size_bytes=$(stat -c%s "$first")
  size_gb=$((size_bytes / 1024 / 1024 / 1024))

  # If threshold is set, skip groups with a small first segment.
  if [ "$MIN_SIZE_GB" -gt 0 ] && [ "$size_gb" -lt "$MIN_SIZE_GB" ]; then
    echo "Skip $key (first segment too small: ${size_gb}GB)"
    continue
  fi

  echo "Merging $key (${files[*]})"

  list_file="concat_${key}.txt"

  printf "%s\n" "${files[@]}" \
    | awk '{print "file '\''" $0 "'\''"}' > "$list_file"

  first_name="${first##*/}"
  first_stem="${first_name%.*}"
  output="${OUT_DIR}/${first_stem}.MP4"

  ffmpeg -hide_banner -loglevel error \
    -f concat -safe 0 -i "$list_file" \
    -c copy "$output"

  merged_sources+=("${files[@]}")

  rm -f "$list_file"
done

if [ "${#merged_sources[@]}" -gt 0 ]; then
  printf -v rm_args '%q ' "${merged_sources[@]}"
  echo
  echo "To remove merged source files run:"
  echo "rm -f -- ${rm_args% }"
fi

echo "Done"