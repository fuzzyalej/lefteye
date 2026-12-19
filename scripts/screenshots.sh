#!/bin/sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
images="$root/docs/images"
work=$(mktemp -d /tmp/lefteye-shots.XXXXXX)
trap 'rm -rf "$work"' EXIT

swift build --package-path "$root/Package" -j 2 --product page-snapshot
snapshot="$(swift build --package-path "$root/Package" --show-bin-path)/page-snapshot"

shoot() {
    sample=$1
    name=$2
    shift 2
    "$snapshot" "$images/$sample.md" "$work/$name" "$@" >/dev/null
    cp "$work/$name/$sample-light.png" "$images/$name.png"
    cp "$work/$name/$sample-dark.png" "$images/$name-dark.png"
    echo "$images/$name.png"
    echo "$images/$name-dark.png"
}

shrink() {
    for file in "$images/$1.png" "$images/$1-dark.png"; do
        sips --resampleWidth "$2" "$file" >/dev/null
    done
}

shoot sample screenshot
shoot release-checklist editing --active "Run the packaging"
shoot handbook blocks
for theme in chapter console lamp draft; do
    shoot field-notes "theme-$theme" --theme "$theme" --width 720
    shrink "theme-$theme" 800
done
