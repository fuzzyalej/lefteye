#!/bin/sh
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
suffix=.cli-test
bundle_id="com.lefteye.Lefteye$suffix"
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
recents="$HOME/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList.ApplicationRecentDocuments"
user_recents="$recents/com.lefteye.lefteye.sfl4"
failures=0
app=""
work=""
windows_checked=1

lefteye_running() {
    pgrep -x Lefteye >/dev/null 2>&1
}

refuse_if_running() {
    if lefteye_running; then
        echo "Lefteye is running. Quit every copy of Lefteye, then run this test again." >&2
        exit 2
    fi
}

echo "This test builds Lefteye and opens its windows for about 30 seconds."
echo "Windows appear in front of other apps. Don't type until it finishes."
refuse_if_running

created=$(mktemp -d "${TMPDIR:-/tmp}/lefteye-cli.XXXXXX") || exit 1
work=$(cd "$created" && pwd -P) || exit 1

recents_fingerprint() {
    if [ -f "$user_recents" ]; then cksum <"$user_recents"; else echo none; fi
}
recents_before=$(recents_fingerprint)

app_pids() {
    [ -n "$app" ] || return 0
    pgrep -f "^$app/Contents/MacOS/Lefteye" || true
}

quit_app() {
    for pid in $(app_pids); do
        osascript -l JavaScript -e "ObjC.import('AppKit'); \$.NSRunningApplication.runningApplicationWithProcessIdentifier($pid).terminate" >/dev/null 2>&1
    done
    tries=0
    while [ -n "$(app_pids)" ] && [ $tries -lt 50 ]; do
        sleep 0.1
        tries=$((tries + 1))
    done
    for pid in $(app_pids); do kill -9 "$pid" 2>/dev/null; done
}

test_recents() {
    ls "$recents/$(echo "$bundle_id" | tr '[:upper:]' '[:lower:]')".sfl* 2>/dev/null
}

forget_test_app() {
    defaults delete "$bundle_id" >/dev/null 2>&1
    rm -f "$HOME/Library/Preferences/$bundle_id.plist"
    rm -rf "$HOME/Library/Saved Application State/$bundle_id.savedState"
    test_recents | while IFS= read -r file; do rm -f "$file"; done
}

cleanup() {
    quit_app
    [ -n "$app" ] && [ -d "$app" ] && "$lsregister" -u "$app" >/dev/null 2>&1
    forget_test_app
    case "$work" in
        */lefteye-cli.??????) rm -rf "$work" ;;
    esac
}
trap cleanup EXIT
trap 'exit 130' INT TERM

pass() { echo "ok    $1"; }
fail() {
    echo "FAIL  $1"
    [ $# -gt 1 ] && echo "      $2"
    failures=$((failures + 1))
}

cat >"$work/windows.swift" <<'SWIFT'
import ApplicationServices

let arguments = CommandLine.arguments
if arguments.count > 1, arguments[1] == "--trusted" { exit(AXIsProcessTrusted() ? 0 : 1) }
for argument in arguments.dropFirst() {
    guard let pid = pid_t(argument) else { continue }
    let app = AXUIElementCreateApplication(pid)
    var windows: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, "AXWindows" as CFString, &windows) == .success,
        let list = windows as? [AXUIElement]
    else { continue }
    for window in list {
        var title: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, "AXTitle" as CFString, &title) == .success, let text = title as? String {
            print(text)
        }
    }
}
SWIFT

window_names() {
    "$work/windows" $(app_pids) 2>/dev/null | tr '\n' ','
}

wait_for_window() {
    tries=0
    while [ $tries -lt 100 ]; do
        case ",$(window_names)" in *",$1"*) return 0 ;; esac
        sleep 0.2
        tries=$((tries + 1))
    done
    return 1
}

run() {
    "$@" >"$work/out" 2>"$work/err"
    status=$?
    out=$(cat "$work/out")
    err=$(cat "$work/err")
}

expect() {
    name=$1 want_status=$2 want_out=$3 want_err=$4
    if [ "$status" != "$want_status" ]; then
        fail "$name" "exit $status, expected $want_status; stderr: $err"
    elif [ "$out" != "$want_out" ]; then
        fail "$name" "stdout: $out"
    elif [ "$err" != "$want_err" ]; then
        fail "$name" "stderr: $err"
    else
        pass "$name"
    fi
}

expect_window() {
    [ $windows_checked -eq 1 ] || return 0
    if wait_for_window "$2"; then pass "$1"; else fail "$1" "no window named $2; windows: $(window_names)"; fi
}

echo "Building Lefteye ($bundle_id) into $work/build"
cd "$root" || exit 1
if command -v xcodegen >/dev/null 2>&1; then
    xcodegen generate --quiet >"$work/xcodegen.log" 2>&1 || { cat "$work/xcodegen.log"; exit 1; }
fi
if ! xcodebuild -project Lefteye.xcodeproj -scheme Lefteye -configuration Debug \
    -derivedDataPath "$work/build" LEFTEYE_BUNDLE_SUFFIX="$suffix" build >"$work/build.log" 2>&1; then
    grep -E "error:|BUILD FAILED" "$work/build.log" | head -40
    exit 1
fi
if ! swiftc -swift-version 5 -o "$work/windows" "$work/windows.swift" >"$work/windows.log" 2>&1; then
    cat "$work/windows.log"
    exit 1
fi
app="$work/build/Build/Products/Debug/Lefteye.app"
cli="$app/Contents/Helpers/lefteye"
version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")
built_id=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$app/Contents/Info.plist")
usage=$(printf '%s\n' "Usage: lefteye <file>..." "Opens Markdown and other text files in Lefteye." \
    "Missing files, folders, and files that aren't text are skipped with an error." "" "Options:" \
    "  --help      Show this help." "  --version   Show the version of Lefteye.")

if [ "$built_id" = "$bundle_id" ]; then pass "test build has its own bundle ID"; else
    fail "test build has its own bundle ID" "$built_id"
    exit 1
fi
if "$work/windows" --trusted; then
    echo "Window checks use Accessibility."
else
    windows_checked=0
    echo "skip  window checks: this terminal has no Accessibility permission."
    echo "      To run them, allow the terminal in System Settings > Privacy & Security > Accessibility."
fi

if [ -x "$cli" ]; then pass "helper is in Contents/Helpers"; else fail "helper is in Contents/Helpers" "$cli"; fi
if codesign --verify --deep --strict "$app" 2>"$work/codesign"; then pass "app signature is valid"; else fail "app signature is valid" "$(cat "$work/codesign")"; fi

docs="$work/docs folder"
mkdir -p "$docs"
for name in README alpha beta "my notes" gamma delta epsilon; do
    printf '# %s\n\nText.\n' "$name" >"$docs/$name.md"
done
printf 'Plain notes.\n' >"$docs/notes.txt"
printf '# License\n\nText without an extension.\n' >"$docs/LICENSE"
printf '{"title": "settings"}\n' >"$docs/settings.json"
printf 'Text with an unknown extension.\n' >"$docs/todo.lefteye-test"
printf '\211PNG\r\n\032\n\000\000\000\rIHDR' >"$docs/picture.png"
printf '\211PNG\r\n\032\n\000\000\000\rIHDR' >"$docs/fake.md"
mkdir "$docs/sub"
cd "$docs" || exit 1

run "$cli"
expect "no arguments prints usage, exit 64" 64 "" "$usage"

run "$cli" --help
expect "--help prints usage to stdout, exit 0" 0 "$usage" ""

run "$cli" --version
expect "--version prints the app version" 0 "lefteye $version" ""

run "$cli" --bogus
expect "unknown option, exit 64" 64 "" "lefteye: unknown option --bogus
$usage"

run "$cli" new.md
expect "missing file, exit 1" 1 "" "lefteye: new.md: No such file"

run "$cli" sub
expect "folder, exit 1" 1 "" "lefteye: sub: Is a folder"

run "$cli" picture.png fake.md
expect "files that aren't text, exit 1" 1 "" "lefteye: picture.png: Not a text file
lefteye: fake.md: Not a text file"
if [ -z "$(app_pids)" ]; then pass "rejected files do not launch the app"; else fail "rejected files do not launch the app"; fi

refuse_if_running
defaults write "$bundle_id" NSRecentDocumentsLimit -int 0

run "$cli" README.md
expect "relative path opens, exit 0" 0 "" ""
if [ -n "$(app_pids)" ]; then pass "app from this build is running"; else fail "app from this build is running"; fi
expect_window "window shows README" "README"

run "$cli" alpha.md "$docs/beta.md"
expect "two files open, exit 0" 0 "" ""
expect_window "window shows alpha" "alpha"
expect_window "window shows beta" "beta"

run "$cli" "my notes.md"
expect "path with spaces opens, exit 0" 0 "" ""
expect_window "window shows my notes" "my notes"

run "$cli" gone.md gamma.md
expect "missing and existing file, exit 1" 1 "" "lefteye: gone.md: No such file"
expect_window "existing file still opens" "gamma"

run "$cli" notes.txt
expect "plain text file opens, exit 0" 0 "" ""
expect_window "window shows notes" "notes"

run "$cli" LICENSE
expect "text file without an extension opens, exit 0" 0 "" ""
expect_window "window shows LICENSE" "LICENSE"

run "$cli" settings.json todo.lefteye-test
expect "text files of other types open, exit 0" 0 "" ""
expect_window "window shows settings" "settings"
expect_window "window shows todo" "todo"

mkdir -p "$work/bin"
ln -s "$cli" "$work/bin/lefteye"
run "$work/bin/lefteye" --version
expect "link to helper finds the app" 0 "lefteye $version" ""
run env PATH="$work/bin:/usr/bin:/bin" lefteye delta.md
expect "link on PATH opens, exit 0" 0 "" ""
expect_window "window shows delta" "delta"

mkdir "$work/sub"
ln -s ../bin/lefteye "$work/sub/lefteye"
run "$work/sub/lefteye" epsilon.md
expect "relative chain of links opens, exit 0" 0 "" ""
expect_window "window shows epsilon" "epsilon"

mkdir "$work/loose"
cp "$cli" "$work/loose/lefteye"
run "$work/loose/lefteye" --version
case "$status $out$err" in
"0 lefteye "* | "69 lefteye: can't find Lefteye.app") pass "tool outside an app falls back to the bundle ID" ;;
*) fail "tool outside an app falls back to the bundle ID" "exit $status: $out $err" ;;
esac

if [ "$(app_pids | wc -l | tr -d ' ')" = 1 ]; then pass "one app process for all files"; else fail "one app process for all files" "$(app_pids)"; fi

quit_app
if [ -z "$(app_pids)" ]; then pass "app quits"; else fail "app quits"; fi

if [ "$(recents_fingerprint)" = "$recents_before" ]; then pass "Open Recent list of Lefteye is unchanged"; else fail "Open Recent list of Lefteye is unchanged"; fi
tries=0
while [ -z "$(test_recents)" ] && [ $tries -lt 50 ]; do
    sleep 0.2
    tries=$((tries + 1))
done
forget_test_app
if [ -z "$(test_recents)" ]; then pass "test build leaves no recent documents list"; else fail "test build leaves no recent documents list" "$(test_recents)"; fi

if [ $failures -ne 0 ]; then
    echo "$failures terminal command tests failed."
    exit 1
fi
if [ $windows_checked -eq 1 ]; then
    echo "All terminal command tests passed."
else
    echo "All terminal command tests passed. Window checks were skipped."
fi
