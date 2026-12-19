#!/bin/sh
set -eu

root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/build/release"
version=$(sed -n 's/^ *MARKETING_VERSION: *"\{0,1\}\([^"]*\)"\{0,1\} *$/\1/p' "$root/project.yml" | head -n 1)
tarball="$out/Lefteye-$version.tar.gz"
dmg="$out/Lefteye-$version.dmg"
tap=lefteye-test/local
formula="$tap/lefteye"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

export HOMEBREW_NO_AUTO_UPDATE=1
export HOMEBREW_NO_INSTALL_CLEANUP=1
export HOMEBREW_NO_ANALYTICS=1
export HOMEBREW_NO_ENV_HINTS=1

brew_prefix=$(brew --prefix)
installed_app="$brew_prefix/opt/lefteye/Lefteye.app"
test_app=""
work=""
mnt=""
tapped=0
installed=0
cache=""

pass() { echo "ok    $1"; }

has_preview() {
    appex="$1/Contents/PlugIns/LefteyeQuickLook.appex"
    [ -d "$appex" ] || return 1
    [ -f "$appex/Contents/Resources/Lefteye_LefteyeUI.bundle/Contents/Resources/themes.json" ] || return 1
    entitlements=$(codesign -d --entitlements - --xml "$appex" 2>/dev/null) || return 1
    case "$entitlements" in
        *get-task-allow*) return 1 ;;
        *com.apple.security.app-sandbox*com.apple.security.temporary-exception.shared-preference.read-only*) return 0 ;;
        *) return 1 ;;
    esac
}
fail() {
    echo "FAIL  $1" >&2
    [ $# -gt 1 ] && echo "      $2" >&2
    exit 1
}

app_pids() {
    [ -n "$test_app" ] || return 0
    pgrep -f -- "^$test_app/Contents/MacOS/Lefteye" || true
}

quit_app() {
    for pid in $(app_pids); do
        osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSRunningApplication.runningApplicationWithProcessIdentifier($pid).terminate" >/dev/null 2>&1 || true
    done
    tries=0
    while [ -n "$(app_pids)" ] && [ $tries -lt 50 ]; do
        sleep 0.1
        tries=$((tries + 1))
    done
    for pid in $(app_pids); do kill -9 "$pid" 2>/dev/null || true; done
}

cleanup() {
    status=$?
    set +e
    quit_app
    if [ -n "$mnt" ] && [ -d "$mnt/Lefteye.app" ]; then
        hdiutil detach -quiet "$mnt" || hdiutil detach -quiet -force "$mnt"
    fi
    [ -n "$test_app" ] && [ -d "$test_app" ] && "$lsregister" -u "$test_app" >/dev/null 2>&1
    if [ $installed -eq 1 ]; then
        brew uninstall --force "$formula" >/dev/null 2>&1
    fi
    if [ $tapped -eq 1 ]; then
        brew untrust --formula "$formula" >/dev/null 2>&1
        brew untap "$tap" >/dev/null 2>&1
    fi
    if [ -n "$cache" ]; then
        rm -f "$cache" "$(brew --cache)/lefteye--$version.tar.gz"
    fi
    case "$work" in
        */lefteye-packaging.??????) rm -rf "$work" ;;
    esac
    if [ $status -eq 0 ]; then echo "PASS"; else echo "FAILED" >&2; fi
    exit $status
}
trap cleanup EXIT
trap 'exit 130' INT TERM

if brew list --formula lefteye >/dev/null 2>&1; then
    fail "lefteye is already installed with Homebrew" "Run brew uninstall lefteye first."
fi
if [ -d "$(brew --repository)/Library/Taps/lefteye-test/homebrew-local" ]; then
    fail "the tap $tap already exists" "Run brew untap $tap first."
fi

if ! preflight=$(osascript -e 'tell application "System Events" to get name of every window of process "Finder"' 2>&1); then
    fail "the terminal can read window names through System Events" "Allow your terminal under System Settings > Privacy & Security > Accessibility and Automation, then run the test again. $preflight"
fi

created=$(mktemp -d "${TMPDIR:-/tmp}/lefteye-packaging.XXXXXX") || exit 1
work=$(cd "$created" && pwd -P) || exit 1
mnt="$work/mnt"
export HOMEBREW_LOGS="$work/logs"

sh "$root/scripts/release.sh"

for binary in "$out/Lefteye.app/Contents/MacOS/Lefteye" "$out/Lefteye.app/Contents/Helpers/lefteye" "$out/Lefteye.app/Contents/PlugIns/LefteyeQuickLook.appex/Contents/MacOS/LefteyeQuickLook"; do
    archs=$(lipo -archs "$binary")
    case " $archs " in
        *" arm64 "*) ;;
        *) fail "$binary is universal" "architectures: $archs" ;;
    esac
    case " $archs " in
        *" x86_64 "*) ;;
        *) fail "$binary is universal" "architectures: $archs" ;;
    esac
done
pass "app, command, and Quick Look extension are universal"

if arch -x86_64 /usr/bin/true >/dev/null 2>&1; then
    intel=$(arch -x86_64 "$out/Lefteye.app/Contents/Helpers/lefteye" --version 2>&1) || fail "the x86_64 command runs" "output: $intel"
    [ "$intel" = "lefteye $version" ] || fail "the x86_64 command prints lefteye $version" "printed: $intel"
    pass "the x86_64 command runs"
else
    echo "skip  the x86_64 command runs (Rosetta is not installed)"
fi

codesign --verify --deep --strict "$out/Lefteye.app" || fail "app passes codesign verification"
pass "app passes codesign verification"
has_preview "$out/Lefteye.app" || fail "app holds a sandboxed Quick Look extension with its resources"
pass "app holds a sandboxed Quick Look extension with its resources"

entries=$(tar -tzf "$tarball" | cut -d / -f 1 | sort -u)
[ "$entries" = "Lefteye.app" ] || fail "tarball holds only Lefteye.app" "top level: $entries"
pass "tarball holds only Lefteye.app"

grep -q "sha256 \"$(shasum -a 256 "$tarball" | cut -d ' ' -f 1)\"" "$root/packaging/lefteye.rb" || fail "formula has the tarball's SHA-256"
grep -q "/v$version/Lefteye-$version.tar.gz\"" "$root/packaging/lefteye.rb" || fail "formula has the release URL"
pass "formula has the release URL and SHA-256"

mkdir -p "$mnt"
hdiutil attach -quiet -nobrowse -readonly -noautoopen -mountpoint "$mnt" "$dmg" || fail "disk image mounts"
pass "disk image mounts"
volume=$(diskutil info "$mnt" | sed -n 's/^ *Volume Name: *//p')
[ "$volume" = "Lefteye $version" ] || fail "volume is named Lefteye $version" "volume name: $volume"
pass "volume is named Lefteye $version"
[ -d "$mnt/Lefteye.app" ] || fail "disk image holds Lefteye.app"
codesign --verify --deep --strict "$mnt/Lefteye.app" || fail "app on the disk image passes codesign verification"
pass "disk image holds a signed Lefteye.app"
has_preview "$mnt/Lefteye.app" || fail "app on the disk image holds a sandboxed Quick Look extension"
pass "app on the disk image holds a sandboxed Quick Look extension"
[ -L "$mnt/Applications" ] && [ "$(readlink "$mnt/Applications")" = "/Applications" ] || fail "disk image holds an Applications link"
pass "disk image holds an Applications link"
hdiutil detach -quiet "$mnt" || fail "disk image detaches"
pass "disk image detaches"

brew tap-new "$tap" --no-git >/dev/null 2>&1 || fail "brew tap-new $tap"
tapped=1
brew trust --formula "$formula" >/dev/null 2>&1 || fail "brew trust --formula $formula"
sed "s|^  url \".*\"|  url \"file://$tarball\"|" "$root/packaging/lefteye.rb" >"$(brew --repository "$tap")/Formula/lefteye.rb"
cache=$(brew --cache "$formula")

brew install "$formula" >"$work/install.log" 2>&1 || {
    cat "$work/install.log" >&2
    installed=1
    fail "brew install $formula"
}
installed=1
pass "brew install $formula"

[ -x "$brew_prefix/bin/lefteye" ] || fail "lefteye is in $brew_prefix/bin"
reported=$("$brew_prefix/bin/lefteye" --version)
[ "$reported" = "lefteye $version" ] || fail "lefteye --version prints lefteye $version" "printed: $reported"
pass "lefteye --version prints lefteye $version"

brew test "$formula" >"$work/test.log" 2>&1 || {
    cat "$work/test.log" >&2
    fail "brew test $formula"
}
pass "brew test $formula"

codesign --verify --deep --strict "$installed_app" || fail "installed app passes codesign verification"
pass "installed app passes codesign verification"
has_preview "$installed_app" || fail "installed app holds a sandboxed Quick Look extension"
pass "installed app holds a sandboxed Quick Look extension"
if xattr -r "$installed_app" | grep -q com.apple.quarantine; then
    fail "installed app has no quarantine attribute"
fi
pass "installed app has no quarantine attribute"

test_app="$work/Lefteye.app"
ditto "$installed_app" "$test_app" || fail "the test copy of the app is created"
rm -rf "$test_app/Contents/PlugIns"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.lefteye.packaging-test" "$test_app/Contents/Info.plist" || fail "the test copy has its own bundle identifier"
codesign --force --deep --sign - --timestamp=none "$test_app" >/dev/null 2>&1 || fail "the test copy is signed ad hoc"
codesign --verify --deep --strict "$test_app" || fail "the test copy passes codesign verification"
pass "test copy of the installed app has the bundle identifier com.lefteye.packaging-test"

printf '# Packaging test\n\nHello.\n' >"$work/Packaging test.md"
open -n -a "$test_app" "$work/Packaging test.md" --args \
    -ApplePersistenceIgnoreState YES -NSQuitAlwaysKeepsWindows NO \
    || fail "the test copy opens a markdown file"
tries=0
while [ -z "$(app_pids)" ] && [ $tries -lt 100 ]; do
    sleep 0.1
    tries=$((tries + 1))
done
[ -n "$(app_pids)" ] || fail "the test copy opens a markdown file" "no Lefteye process started"
windows=""
tries=0
while [ $tries -lt 50 ]; do
    pid=$(app_pids | head -n 1)
    [ -n "$pid" ] || fail "the test copy keeps running" "the process ended"
    windows=$(osascript -e "tell application \"System Events\" to get name of every window of (first process whose unix id is $pid)" 2>/dev/null || true)
    case "$windows" in *"Packaging test"*) break ;; esac
    sleep 0.2
    tries=$((tries + 1))
done
case "$windows" in
    *"Packaging test"*) ;;
    *) fail "the test copy shows the markdown file" "windows: $windows" ;;
esac
pass "the test copy opens a markdown file"
quit_app
[ -z "$(app_pids)" ] || fail "the test copy quits"
pass "the test copy quits"
"$lsregister" -u "$test_app" >/dev/null 2>&1 || true
rm -rf "$test_app"
test_app=""
rm -f "$work/Packaging test.md"

brew uninstall "$formula" >/dev/null 2>&1 || fail "brew uninstall $formula"
installed=0
[ ! -e "$brew_prefix/bin/lefteye" ] && [ ! -L "$brew_prefix/bin/lefteye" ] || fail "uninstall removes lefteye from $brew_prefix/bin"
[ ! -d "$brew_prefix/Cellar/lefteye" ] || fail "uninstall removes the keg"
pass "brew uninstall leaves nothing behind"

brew untrust --formula "$formula" >/dev/null 2>&1 || true
brew untap "$tap" >/dev/null 2>&1 || fail "brew untap $tap"
tapped=0
rm -f "$cache" "$(brew --cache)/lefteye--$version.tar.gz"
cache=""
pass "test tap and download removed"
