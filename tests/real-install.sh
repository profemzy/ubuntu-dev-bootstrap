#!/bin/bash
# Really installs items, on a machine that is thrown away afterwards. Run as root, with a normal user "tester".
# Usage: tests/real-install.sh PART PARTS      every PARTS-th item of apply.sh --list, starting at PART
#        tests/real-install.sh ID,ID...

set -euo pipefail

[ "${CI:-}" = true ] || { echo "This changes the whole system. It only runs in CI." >&2; exit 1; }

folder="$(cd "$(dirname "$0")/.." && pwd)"
if [ $# -eq 2 ]; then
    items="$(bash "$folder/apply.sh" --list | awk -v part="$1" -v parts="$2" 'NR % parts == part - 1' | paste -sd, -)"
else
    items="$1"
fi
echo "Items: $items"

apply() {
    env -u HOME -u USER -u LANG /bin/bash "$folder/apply.sh" --user tester --items "$items" \
        --git-user-name "Zoë O'Neil" --git-user-email zoe@example.com \
        --dotfiles-url https://github.com/profemzy/dotfiles.git --events "$@" </dev/null | tee /tmp/output
}

# expect <what> <allowed pattern>: every item has a result, and the result is one of the allowed ones.
expect() {
    local wrong
    wrong="$(grep '^@@BOOTSTRAP_ITEM_DONE@@' /tmp/output | grep -vE "\"status\":\"($2)\"" || true)"
    if [ -n "$wrong" ]; then
        echo "::error::$1: $wrong"
        exit 1
    fi
    [ "$(grep -c '^@@BOOTSTRAP_ITEM_START@@' /tmp/output)" -eq "$(grep -c '^@@BOOTSTRAP_ITEM_DONE@@' /tmp/output)" ]
}

# The only good reasons not to install something here.
skips='skipped","message":"(Only for WSL|There is no Linux build for|[^"]* has no package for it|Not needed)[^"]*'

echo "::group::Dry run"
before="$(find /home/tester /etc /usr -xdev | sort | sha256sum)"
apply --dry-run
expect "Dry run" "planned|already-present|$skips"
[ "$before" = "$(find /home/tester /etc /usr -xdev | sort | sha256sum)" ] || { echo "::error::The dry run changed something"; exit 1; }
echo "::endgroup::"

echo "::group::Install"
apply || true
expect "Install" "installed|already-present|$skips"
echo "::endgroup::"

echo "::group::Second run"
apply
expect "Second run" "already-present|$skips"
echo "::endgroup::"

echo "::group::Check and update"
apply --check
expect "Check" 'installed|missing|unknown","message":"(There is no Linux build|Only for WSL)[^"]*'
apply --update
expect "Update" "already-present|updated|skipped"
echo "::endgroup::"

strangers="$(find /home/tester ! -user tester)"
[ -z "$strangers" ] || { echo "::error::Not owned by the user: $strangers"; exit 1; }
echo "Everything in the home folder belongs to its user"
