#!/bin/zsh
# Invoked from the installed bundle. Only user-facing errors go to stdout.
set -eu
setopt pipefail
export GIT_TERMINAL_PROMPT=0
export GIT_SSH_COMMAND='/usr/bin/ssh -o BatchMode=yes -o ConnectTimeout=15'

fail() { print -r -- "$1"; exit 1; }

checkout="$1"
installed="$2"
target="$3"
staged="$4"
installed_app="$5"
[[ "$installed" =~ '^[0-9a-f]{40}$' && "$target" =~ '^[0-9a-f]{40}$' && "$target" != "$installed" ]] ||
    fail "Check for updates again to get the latest revision."
cd -P -- "$checkout" || fail "Open your Codex Pace checkout and run Scripts/install.sh."
[[ "$(git rev-parse --show-toplevel)" == "$PWD" ]] || fail "The Codex Pace checkout could not be found."

check_checkout() {
    [[ "$(git symbolic-ref --quiet HEAD)" == refs/heads/main ]] || fail "Switch the checkout to main and try again."
    case "$(git config --get remote.origin.url)" in
        https://github.com/ayaksic/codex-pace|https://github.com/ayaksic/codex-pace.git|git@github.com:ayaksic/codex-pace.git|ssh://git@github.com/ayaksic/codex-pace.git) ;;
        *) fail "The checkout’s origin does not point to ayaksic/codex-pace." ;;
    esac
    local changes marker
    changes="$(git status --porcelain --untracked-files=normal)" || fail "Could not read the checkout."
    [[ -z "$changes" ]] || fail "The checkout has local changes. Finish your work and try again."
    for marker in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply sequencer BISECT_START; do
        [[ ! -e "$(git rev-parse --git-path "$marker")" ]] || fail "Finish the Git operation in progress and try again."
    done
}

check_checkout
git fetch --no-tags origin refs/heads/main:refs/remotes/origin/main >&2 || fail "Could not fetch origin/main. Check your connection and Git access."
[[ "$(git rev-parse refs/remotes/origin/main)" == "$target" ]] || fail "Main has changed. Check for updates again."
git merge-base --is-ancestor "$installed" "$target" || fail "This update does not advance the installed revision."
check_checkout
git merge-base --is-ancestor HEAD "$target" || fail "Local main is ahead or has diverged. Review the checkout and try again."
git -c merge.autoStash=false merge --ff-only --no-autostash --no-overwrite-ignore "$target" >&2 || fail "Could not fast-forward the checkout."
check_target() {
    check_checkout
    [[ "$(git rev-parse HEAD)" == "$target" ]] || fail "The checkout changed during the update. Try again."
}
check_target
./Scripts/build-app.sh >&2 || fail "Build failed. Run Scripts/build-app.sh in the checkout for details."
check_target
/usr/bin/ditto "dist/Codex Pace.app" "$staged" || fail "Could not stage the new app. Check available disk space."
/usr/bin/codesign --verify --deep --strict "$staged" || fail "The new app failed signature verification."
# An ad hoc build's requirement changes with each build. Allow the first
# transition to a certificate, then require continuity on subsequent updates.
signature="$(/usr/bin/codesign -dv "$installed_app" 2>&1)" || fail "Could not read the installed app’s signature."
if ! /usr/bin/grep -qx 'Signature=adhoc' <<< "$signature"; then
    requirement="$(/usr/bin/codesign -d -r- "$installed_app" 2>&1 | sed -n 's/^designated => //p')" ||
        fail "Could not read the installed app’s signing requirement."
    [[ -n "$requirement" ]] || fail "The installed app’s signing requirement is missing."
    /usr/bin/codesign --verify --strict -R="$requirement" "$staged" ||
        fail "The update has a different signing identity. Check codexpace.signingIdentity in your checkout."
fi
if [[ -f "$installed_app/Contents/embedded.provisionprofile" && ! -f "$staged/Contents/embedded.provisionprofile" ]]; then
    fail "Restore the iCloud signing profile before updating the sync-enabled app."
fi
plist="$staged/Contents/Info.plist"
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$plist")" == com.andrew.codex-pace &&
   "$(/usr/bin/plutil -extract CodexPaceSourceState raw "$plist")" == clean &&
   "$(/usr/bin/plutil -extract CodexPaceSourceRevision raw "$plist")" == "$target" ]] ||
    fail "The built app does not match the requested revision."
