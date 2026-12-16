#!/bin/sh
set -eu

TAG="${1:?Usage: update-release-notes.sh <release-tag>}"

CHART="telicent-core"
MAIN="charts/$CHART/Chart.yaml"
PIPELINE="charts/$CHART/charts/document-pipeline/Chart.yaml"
MAPPING=".github/release-components.yaml"

for file in "$MAIN" "$PIPELINE" "$MAPPING"; do
  if [ ! -f "$file" ]; then
    echo "Missing file: $file" >&2
    exit 1
  fi
done

BODY=$(mktemp)
TABLE=$(mktemp)
OUTPUT=$(mktemp)

trap 'rm -f "$BODY" "$TABLE" "$OUTPUT"' 0 HUP INT TERM

# Get existing GitHub release notes
gh release view "$TAG" --json body --jq .body > "$BODY"

# Generate a component release table
add_table() {
  chart_file="$1"
  mapping_path="$2"
  heading="$3"
  filter="$4"

  echo "" >> "$TABLE"
  echo "| $heading | Version | Release |" >> "$TABLE"
  echo "|---|---|---|" >> "$TABLE"

  yq -r "$filter | [.name, .version] | @tsv" "$chart_file" |
  while IFS="$(printf '\t')" read -r name version; do
    [ -n "$name" ] || continue

    repo=$(COMPONENT="$name" yq -r \
      "${mapping_path}[strenv(COMPONENT)].repository" "$MAPPING")

    pattern=$(COMPONENT="$name" yq -r \
      "${mapping_path}[strenv(COMPONENT)].tag_pattern" "$MAPPING")

    if [ "$repo" = "null" ] || [ "$pattern" = "null" ]; then
      echo "Missing mapping for $name" >&2
      exit 1
    fi

    tag=$(printf '%s' "$pattern" | sed "s/{version}/$version/g")
    url="https://github.com/$repo/releases/tag/$tag"

    echo "| $name | $version | [$tag]($url) |" >> "$TABLE"
  done
}

# Dependencies, excluding document-pipeline
add_table "$MAIN" \
  ".charts.\"$CHART\"" \
  "Component" \
  '.dependencies[] | select(.name != "document-pipeline")'

# Dependencies inside document-pipeline
add_table "$PIPELINE" \
  ".charts.\"$CHART\".\"document-pipeline\".subcharts" \
  "Document pipeline" \
  '.dependencies[]'

# Remove previously generated component tables
awk '
  /<!-- component-releases:start -->/ { skip=1; next }
  /<!-- component-releases:end -->/ { skip=0; next }
  !skip { print }
' "$BODY" > "$OUTPUT"

# Add the new component tables
{
  cat "$OUTPUT"
  echo ""
  echo "<!-- component-releases:start -->"
  cat "$TABLE"
  echo "<!-- component-releases:end -->"
} > "$BODY"

# Update the existing GitHub release
gh release edit "$TAG" --notes-file "$BODY"

echo "Updated release notes for $TAG"
