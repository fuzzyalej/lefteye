#!/bin/sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/build/release"
derived="$out/DerivedData"
app="$out/Lefteye.app"
helper="$app/Contents/Helpers/lefteye"
appex="$app/Contents/PlugIns/LefteyeQuickLook.appex"
entitlements="$out/QuickLook.entitlements"
version=$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([^"]*\)"\{0,1\} *$/\1/p' "$root/project.yml" | head -n 1)

for tool in xcodegen xcodebuild codesign hdiutil; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "release: $tool not found" >&2
        exit 1
    fi
done

if [ -n "$(git -C "$root" status --porcelain --untracked-files=no)" ]; then
    echo "release: the working tree has uncommitted changes; commit or stash them first" >&2
    exit 1
fi
commit=$(git -C "$root" rev-parse --short HEAD)

if [ -z "$version" ]; then
    echo "release: MARKETING_VERSION not found in project.yml" >&2
    exit 1
fi

tarball="$out/Lefteye-$version.tar.gz"
dmg="$out/Lefteye-$version.dmg"
url="https://github.com/fuzzyalej/lefteye/releases/download/v$version/Lefteye-$version.tar.gz"
stage=""

cleanup() {
    [ -n "$stage" ] && rm -rf "$stage"
    return 0
}
trap cleanup EXIT
trap 'exit 130' INT TERM

sign() {
    if ! codesign --force --sign - --timestamp=none "$@" 2>"$out/sign.log"; then
        cat "$out/sign.log" >&2
        exit 1
    fi
    rm -f "$out/sign.log"
}

echo "==> Building Lefteye $version from commit $commit"
mkdir -p "$out"
rm -rf "$app" "$tarball" "$dmg"
(cd "$root" && xcodegen generate --quiet)
if ! xcodebuild \
    -project "$root/Lefteye.xcodeproj" \
    -scheme Lefteye \
    -configuration Release \
    -derivedDataPath "$derived" \
    -destination "generic/platform=macOS" \
    ARCHS="arm64 x86_64" \
    ONLY_ACTIVE_ARCH=NO \
    clean build >"$out/build.log" 2>&1; then
    tail -n 40 "$out/build.log" >&2
    echo "release: build failed, see $out/build.log" >&2
    exit 1
fi
ditto "$derived/Build/Products/Release/Lefteye.app" "$app"

for binary in "$app/Contents/MacOS/Lefteye" "$helper" "$appex/Contents/MacOS/LefteyeQuickLook"; do
    archs=$(lipo -archs "$binary")
    for arch in arm64 x86_64; do
        case " $archs " in
            *" $arch "*) ;;
            *)
                echo "release: $binary lacks $arch: $archs" >&2
                exit 1
                ;;
        esac
    done
done

echo "==> Signing"
xattr -cr "$app"
codesign -d --entitlements - --xml "$appex" >"$entitlements" 2>/dev/null
/usr/libexec/PlistBuddy -c "Delete :com.apple.security.get-task-allow" "$entitlements" >/dev/null 2>&1 || true
if ! grep -q "com.apple.security.app-sandbox" "$entitlements"; then
    echo "release: $appex has no sandbox entitlement" >&2
    exit 1
fi
sign --deep "$app"
sign --identifier com.lefteye.Lefteye.QuickLook --entitlements "$entitlements" "$appex"
sign --identifier com.lefteye.lefteye "$helper"
sign --identifier com.lefteye.Lefteye "$app"
rm -f "$entitlements"
codesign --verify --deep --strict "$app"

echo "==> Packing $tarball"
COPYFILE_DISABLE=1 tar --no-mac-metadata --no-xattrs --uid 0 --gid 0 -czf "$tarball" -C "$out" Lefteye.app

echo "==> Packing $dmg"
stage=$(mktemp -d "${TMPDIR:-/tmp}/lefteye-dmg.XXXXXX")
ditto "$app" "$stage/Lefteye.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname "Lefteye $version" -srcfolder "$stage" -fs HFS+ -format ULFO -ov "$dmg"
hdiutil verify -quiet "$dmg"

tar_sha=$(shasum -a 256 "$tarball" | cut -d ' ' -f 1)
dmg_sha=$(shasum -a 256 "$dmg" | cut -d ' ' -f 1)

sed \
    -e "s|@URL@|$url|g" \
    -e "s|@SHA256@|$tar_sha|g" \
    "$root/packaging/lefteye.rb.template" >"$root/packaging/lefteye.rb"

echo "==> Done"
echo "$tar_sha  $tarball"
echo "$dmg_sha  $dmg"
echo "Formula: $root/packaging/lefteye.rb"
