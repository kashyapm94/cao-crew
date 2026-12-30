#!/usr/bin/env bash
# Check cao-crew against a real CAO: tests/real-cao.sh [path to cao]
# Installs and cleans profiles in a temporary home folder. It never launches an
# agent or contacts cao-server: a wrapper answers those two commands.
set -uo pipefail

here=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
REAL_CAO=$(command -v "${1:-cao}") || { echo "cao not found: ${1:-cao}" >&2; exit 1; }
case $REAL_CAO in /*) ;; *) REAL_CAO=$PWD/$REAL_CAO ;; esac
python=$(python3 -c 'import sys; print(sys.executable)') || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/cao-crew-real.XXXXXX") || exit 1
work=$(cd -- "$work" && pwd -P) # macOS: /var is a symlink
trap 'rm -rf -- "$work"' EXIT

# These would point CAO or cao-crew at real folders.
for name in $(env | sed -nE 's/^((AWS|CAO|KIRO|XDG|GIT)_[A-Z_]*)=.*/\1/p'); do unset "$name"; done
export HOME=$work/home TMPDIR=$work/tmp LAUNCHED=$work/launched REAL_CAO
mkdir -p "$HOME" "$TMPDIR" "$work/bin"
cat >"$work/bin/cao" <<'WRAPPER'
#!/bin/sh
case $1 in
  session) exit 0 ;;
  launch) shift; printf '%s\n' "$*" >"$LAUNCHED" ;;
  *) exec "$REAL_CAO" "$@" ;;
esac
WRAPPER
chmod +x "$work/bin/cao"
export PATH=$work/bin:$PATH

failed=0
check() {
  local label=$1
  shift
  if "$@"; then printf 'ok    %s\n' "$label"; else
    printf 'FAIL  %s\n' "$label"
    failed=$((failed + 1))
  fi
}
crew() { (cd -- "$repo" && "$BASH" "$here/cao-crew" "$@") >"$work/log" 2>&1; }
show_log() { sed 's/^/      /' "$work/log"; }
in_log() { grep -qF -- "$1" "$work/log" || { show_log; return 1; }; }
profile() {
  printf -- '---\nname: %s\ndescription: d\n%s\nrole: developer\n---\n\nHi.\n' "$1" "$2" \
    >"$repo/.cao/agents/$1.md"
}
# Everything in the home folder named after this repo's profiles.
installed() { find "$HOME" -name "app-*" | sort; }

"$REAL_CAO" --version || exit 1

repo=$work/app
git init -q "$repo"
crew init
check "cao-crew init" test -f "$repo/.cao/agents/supervisor.md"
for file in "$repo"/.cao/agents/*.md; do
  check "cao accepts the starter ${file##*/}" "$REAL_CAO" profile validate "$file"
done

profile broken "provider: nonsense"
if crew; then ok=false; else ok=true; fi
check "an invalid provider stops cao-crew" "$ok"
check "the invalid provider is named" in_log "invalid provider: nonsense"
check "nothing was installed" test -z "$(installed)"
rm -f -- "$repo/.cao/agents/broken.md"

# These providers get a file of their own.
for provider in kiro_cli copilot_cli opencode_cli; do profile "$provider" "provider: $provider"; done
profile none "tags: [x]"
if crew; then ok=true; else ok=false; show_log; fi
check "cao-crew installs and launches" "$ok"
check "a missing provider is noticed" in_log "none.md has no provider"
if grep -q '^--agents app-[0-9]*-supervisor$' "$LAUNCHED" 2>/dev/null; then ok=true; else ok=false; fi
check "the supervisor is launched" "$ok"

name=$(sed 's/^--agents //; s/-supervisor$//' "$LAUNCHED" 2>/dev/null)
for file in ".aws/cli-agent-orchestrator/agent-store/$name-supervisor.md" \
  ".aws/cli-agent-orchestrator/agent-context/$name-supervisor.md" \
  ".kiro/agents/$name-kiro_cli.json" ".kiro/agents/$name-none.json" \
  ".copilot/agents/$name-copilot_cli.agent.md" ".aws/opencode/agents/$name-opencode_cli.md"; do
  check "installed ~/$file" test -f "$HOME/$file"
done
check "agents get the installed names" \
  grep -qF "$name-developer" "$HOME/.aws/cli-agent-orchestrator/agent-store/$name-supervisor.md"

rm -rf -- "${repo:?}"
"$python" -I "$here/tests/pty.py" /dev/null y "$BASH" "$here/cao-crew" clean >"$work/log" 2>&1
status=$?
check "cao-crew clean succeeds" test "$status" -eq 0
if grep -q warning "$work/log"; then ok=false; else ok=true; fi
check "clean gives no warnings" "$ok"
# Also finds files in places that `clean` doesn't know about.
left=$(installed)
check "clean leaves nothing behind" test -z "$left"
[ -z "$left" ] || printf '      %s\n' "$left"
[ "$failed" -eq 0 ] || show_log

"$REAL_CAO" launch --help >"$work/log" 2>&1
for flag in --agents --headless --auto-approve --async --session-name --env; do
  check "cao launch has $flag" in_log "  $flag "
done

# An invalid provider makes CAO list the valid ones. mock_cli is for its own tests.
"$REAL_CAO" install --provider=nonsense missing.md >"$work/log" 2>&1
actual=$(tr '\n' ' ' <"$work/log" | sed 's/.*is not one of//' | grep -oE "[a-z][a-z_]+" |
  grep -v '^mock_cli$' | sort)
# shellcheck disable=SC2016 # literal backticks
documented=$(grep '^| `provider` ' "$here/docs/profiles.md" | grep -oE '`[a-z_]+`' | tr -d '`' |
  grep -v '^provider$' | sort -u)
if [ "$actual" = "$documented" ]; then ok=true; else
  ok=false
  printf '%s\n' "$documented" >"$work/documented"
  printf '%s\n' "$actual" | diff "$work/documented" - | sed 's/^/      /'
fi
check "docs/profiles.md lists CAO's providers" "$ok"

[ "$failed" -eq 0 ] || { printf '%d failed\n' "$failed"; exit 1; }
