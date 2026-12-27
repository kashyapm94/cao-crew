#!/usr/bin/env bash
# Tests for cao-crew and install.sh, using a stubbed `cao`. No real CAO needed.
# shellcheck disable=SC2016 # stub scripts and profiles contain literal $ signs
set -uo pipefail

here=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/cao-crew-tests.XXXXXX")
work=$(cd -- "$work" && pwd -P) # macOS: /var is a symlink
trap 'rm -rf -- "$work"' EXIT

unset GIT_DIR GIT_WORK_TREE CAO_API_HOST CAO_API_PORT XDG_STATE_HOME
export GIT_CEILING_DIRECTORIES=$work
# A developer's own settings would show up in messages.
for name in $(env | sed -nE 's/^((AWS|KIRO|CLAUDE_CODE_USE)_[A-Z_]*)=.*/\1/p'); do unset "$name"; done
export HOME=$work/home TMPDIR=$work/tmp STUB=$work/stub
mkdir -p "$HOME" "$TMPDIR" "$STUB" "$work/bin"
export PATH=$work/bin:$PATH

cat >"$work/bin/cao" <<'STUB_CAO'
#!/bin/sh
echo "$1" >>"$STUB/calls"
case $1 in
  session)
    [ "$2" = list ] || exit 2
    if [ -e "$STUB/probe-hangs" ] && [ -e "$STUB/server-pid" ]; then
      echo "$$" >"$STUB/probe-pid"
      exec sleep 60
    fi
    [ ! -e "$STUB/server-down" ] || { echo "Error: Failed to connect to cao-server" >&2; exit 1; }
    echo "No active sessions" ;;
  profile)
    [ "$2" = show ] || exit 2
    case $3 in
      developer | reviewer) ;;
      *.md)
        [ ! -e "$STUB/show-fails" ] || { echo "Error: Error reading profile" >&2; exit 1; }
        [ ! -e "$STUB/show-empty" ] || exit 0
        # Like CAO, print the description first, which can span several lines.
        printf 'Profile: %s\n  name:         x\n  description:  d\n' "$3"
        cat "$STUB/description" 2>/dev/null
        printf '  role:         (none)\n'
        # CAO prints "(none)" for no key and "None" for a key without a value.
        awk '
          /^---$/ && ++dashes == 2 { exit }
          /^provider:/ {
            found = 1
            sub(/^provider:[ ]*/, ""); sub(/[ ]*#.*/, "")
            if ($0 == "") $0 = "None"
            gsub(/"/, "")
            print "  provider:     " $0
          }
          END { if (!found) print "  provider:     (none)" }
        ' "$3"
        printf '  prompt:       4 chars\n' ;;
      *) exit 1 ;;
    esac ;;
  install)
    case $2 in
      --provider=*)
        [ "$#" -eq 3 ] || exit 2
        echo "${2#--provider=}" >>"$STUB/probes"
        case ${2#--provider=} in
          claude_code | codex | kiro_cli) ;;
          *)
            echo "Error: Invalid value for '--provider': '${2#--provider=}' is not one of 'kiro_cli', 'claude_code'." >&2
            exit 2 ;;
        esac
        case $3 in *.md) ;; *) exit 0 ;; esac
        [ -e "$3" ] || { echo "Error: File not found: $3" >&2; exit 1; }
        exit 0 ;;
    esac
    [ "$#" -eq 2 ] || exit 2
    echo "install chatter"
    printf '%s\n' "$2" >"$STUB/install-path"
    cp "$2" "$STUB/installed.md"
    cp "$2" "$STUB/installed-$(basename "$2")"
    [ ! -e "$STUB/install-fails" ] || exit 1 ;;
  launch)
    ls -A "$TMPDIR" >"$STUB/tmp-at-launch"
    pwd -P >"$STUB/launch-dir"
    shift
    printf '<%s>\n' "$@" >"$STUB/launch-args"
    echo "launch output"
    exit "$(cat "$STUB/launch-status" 2>/dev/null || echo 0)" ;;
  *) exit 2 ;;
esac
STUB_CAO
cat >"$work/bin/cao-server" <<'STUB_SERVER'
#!/bin/sh
STUB=$HOME/../stub # cao-crew removes $STUB from the environment
env >"$STUB/server-env"
echo "$$" >"$STUB/server-pid"
pwd -P >"$STUB/server-dir"
echo "server args: $#"
[ ! -e "$STUB/other-server" ] || (sleep 3; rm "$STUB/server-down") &
[ ! -e "$STUB/server-exits" ] || { echo "server failure" >&2; exit 1; }
[ -e "$STUB/server-hangs" ] || rm "$STUB/server-down"
exec sleep 60
STUB_SERVER
chmod +x "$work/bin/cao" "$work/bin/cao-server"

passed=0 failed=0
ok() { passed=$((passed + 1)); }
fail() {
  failed=$((failed + 1))
  printf 'FAIL: %s: %s\n' "$current" "$1"
  [ -z "${2-}" ] || printf '%s\n' "$2" | sed 's/^/    /'
}
eq() { if [ "$1" = "$2" ]; then ok; else fail "$3" "expected: $1
got:      $2"; fi; }
has() { case $1 in *"$2"*) ok ;; *) fail "missing '$2'" "$1" ;; esac }

# Run cao-crew in directory $1; sets $status, $out and $err.
crew() {
  local dir=$1
  shift
  (cd -- "$dir" && exec "$BASH" "$here/cao-crew" "$@") >"$work/out" 2>"$work/err"
  status=$?
  out=$(cat "$work/out") err=$(cat "$work/err")
  eq "" "$(ls -A "$TMPDIR")" "temp files left behind"
}
calls() { [ ! -e "$STUB/calls" ] || tr '\n' ' ' <"$STUB/calls"; }
installed_name() { basename "$(cat "$STUB/install-path")" .md; }

# Start test $1 with clean stub state.
t() {
  current=$1
  rm -rf "$STUB"
  mkdir -p "$STUB"
}
# Create repo $1 with profile $2 (default: developer) read from stdin.
repo() {
  mkdir -p "$work/$1/.cao/agents"
  git init -q "$work/$1"
  cat >"$work/$1/.cao/agents/${2:-developer}.md"
}
crc() { printf '%s' "$1" | cksum | cut -d' ' -f1; }
simple_profile() { printf -- '---\nname: x\ndescription: d\n---\nbody\n'; }

t "launch from a subdirectory"
repo "My App.v2" <<'P'
---
name: original
description: demo
provider: claude_code
mcpServers:
  tool:
    name: nested
---

name: body stays
---
P
mkdir -p "$work/My App.v2/a/b"
crew "$work/My App.v2/a/b" --headless --auto-approve "two words" ""
eq 0 "$status" "exit status"
name=$(installed_name)
eq "My-App-v2-$(crc "$work/My App.v2")-developer" "$name" "name"
eq "profile install session install launch " "$(calls)" "calls"
eq "$work/My App.v2" "$(cat "$STUB/launch-dir")" "launch directory"
eq "<--agents>
<$name>
<--headless>
<--auto-approve>
<two words>
<>" "$(cat "$STUB/launch-args")" "launch arguments"
eq "" "$(cat "$STUB/tmp-at-launch")" "temp file present during launch"
eq "launch output" "$out" "stdout"
has "$err" "install chatter"
eq "---
description: demo
provider: claude_code
mcpServers:
  tool:
    name: nested
name: $name
---

name: body stays
---" "$(cat "$STUB/installed.md")" "installed profile"
has "$(cat "$work/My App.v2/.cao/agents/developer.md")" "name: original"

t "launch without extra arguments"
crew "$work/My App.v2"
eq 0 "$status" "exit status"
eq "<--agents>
<$name>" "$(cat "$STUB/launch-args")" "launch arguments"

t "edits are reinstalled under the same name"
printf 'edited\n' >>"$work/My App.v2/.cao/agents/developer.md"
crew "$work/My App.v2"
eq "$name" "$(installed_name)" "name"
has "$(cat "$STUB/installed.md")" "edited"

t "launch exit status is passed on"
echo 7 >"$STUB/launch-status"
crew "$work/My App.v2"
eq 7 "$status" "exit status"

t "same folder name in different places"
simple_profile | repo one/app
simple_profile | repo two/app
crew "$work/one/app"
first=$(installed_name)
crew "$work/two/app"
second=$(installed_name)
if [ "$first" != "$second" ]; then ok; else fail "names collide: $first"; fi

t "linked worktrees get their own name"
git -C "$work/one/app" add .cao
git -C "$work/one/app" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false \
  commit -qm init
git -C "$work/one/app" worktree add -q "$work/three/app" -b other
crew "$work/three/app"
eq 0 "$status" "exit status"
eq "app-$(crc "$work/three/app")-developer" "$(installed_name)" "name"

long=$(printf 'x%.0s' 1 2 3 4 5 6 7 8 9 10)
for dir in "$long$long$long$long$long$long$long$long" .dotfiles -dash 'ünï "q" $x' '日本'; do
  t "valid CAO name for folder $dir"
  simple_profile | repo "names/$dir"
  crew "$work/names/$dir"
  eq 0 "$status" "exit status"
  valid=$(installed_name | LC_ALL=C grep -E '^[A-Za-z0-9_][A-Za-z0-9_-]{0,63}$')
  eq "$(installed_name)" "$valid" "name is not one CAO accepts"
done

# Expect profile $2 to install as frontmatter $3, where NAME is the final name.
renders() {
  t "frontmatter: $1"
  printf '%b' "$2" | repo fm
  crew "$work/fm"
  eq 0 "$status" "exit status"
  eq "$(printf '%b' "$3" | sed "s/NAME/$(installed_name)/")" "$(cat "$STUB/installed.md")" "profile"
}
renders "missing name" '---\ndescription: d\n---\nb\n' '---\ndescription: d\nname: NAME\n---\nb'
renders "quoted key" '---\n"name" : x\na: b\n---\n' '---\na: b\nname: NAME\n---'
renders "folded name" '---\nname: >\n  x\n\n  y\na: b\n---\n' '---\na: b\nname: NAME\n---'
renders "similar keys" '---\nname_x: 1\nnames: 2\n---\n' '---\nname_x: 1\nnames: 2\nname: NAME\n---'
renders "indented block" '---\n  # c\n  name: x\n  a: b\n---\n' '---\n  # c\n  a: b\n  name: NAME\n---'
renders "CRLF" '---\r\nname: x\r\na: b\r\n---\r\nb\r\n' '---\na: b\r\nname: NAME\n---\nb\r'
renders "BOM and blank line" '\0357\0273\0277\n---\nname: x\n---\n' '---\nname: NAME\n---'
renders "no final newline" '---\nname: x\n---' '---\nname: NAME\n---'

for content in '' 'just text\n' 'text\n---\nname: x\n---\n' '---\nname: x\nnever closed\n'; do
  t "no frontmatter: $content"
  printf '%b' "$content" | repo nofm
  crew "$work/nofm"
  eq 1 "$status" "exit status"
  has "$err" "has no frontmatter"
  eq "" "$(calls)" "calls"
done

t "server not running"
touch "$STUB/server-down"
crew "$work/one/app"
eq 1 "$status" "exit status"
has "$err" "cannot reach cao-server"
has "$err" "Failed to connect"
eq "profile session " "$(calls)" "calls"

server_log=$HOME/.local/state/cao-crew/server.log

t "--start-server with a running server"
crew "$work/one/app" --start-server --headless
eq 0 "$status" "exit status"
eq "profile session install launch " "$(calls)" "calls"
eq "<--agents>
<$(installed_name)>
<--headless>" "$(cat "$STUB/launch-args")" "launch arguments"
if [ -e "$STUB/server-pid" ]; then fail "started a second server"; else ok; fi

t "--start-server starts a server that outlives the session"
touch "$STUB/server-down"
# The reader sees end-of-file only if the server doesn't hold the pipe open.
mkfifo "$STUB/pipe"
(cat "$STUB/pipe" && touch "$STUB/pipe-closed") &
AWS_PROFILE=secret-value DATABASE_URL=secret-value log=secret-value CAO_LOG_LEVEL=DEBUG https_proxy=proxy \
  crew "$work/one/app" --start-server --env AWS_PROFILE=dev 3>"$STUB/pipe" 12>&3
eq 0 "$status" "exit status"
eq "launch output" "$out" "stdout"
pid=$(cat "$STUB/server-pid")
has "$err" "starting cao-server (pid $pid), log: $server_log"
has "$err" "stop it with: kill $pid"
has "$err" "not shared with the server: AWS_PROFILE;"
case $(cat "$STUB/server-env") in *secret-value*) fail "server got the caller's variables" ;; *) ok ;; esac
has "$(cat "$STUB/server-env")" "CAO_LOG_LEVEL=DEBUG"
has "$(cat "$STUB/server-env")" "https_proxy=proxy"
has "$(cat "$STUB/launch-args")" "<AWS_PROFILE=dev>"
case $err in *secret-value*) fail "printed a variable's value" ;; *) ok ;; esac
has "$(cat "$server_log")" "server args: 0"
eq "$HOME" "$(cat "$STUB/server-dir")" "server directory"
eq "$pid" "$(ps -o pgid= -p "$pid" | tr -d ' ')" "process group"
kill -HUP "$pid"
sleep 1
if [ -e "$STUB/pipe-closed" ]; then ok; else fail "server holds the caller's files open"; fi
if kill "$pid" 2>/dev/null; then ok; else fail "server did not survive a hangup"; fi

t "--start-server when the server exits"
touch "$STUB/server-down" "$STUB/server-exits"
CAO_CREW_SERVER_TIMEOUT=2 crew "$work/one/app" --start-server
eq 1 "$status" "exit status"
has "$err" "server failure"
has "$err" "exited before it was ready; see $server_log"
case $(calls) in *install* | *launch*) fail "went on without a server" ;; *) ok ;; esac

t "--start-server when another server wins the race"
touch "$STUB/server-down" "$STUB/server-exits" "$STUB/other-server"
AWS_PROFILE=x crew "$work/one/app" --start-server
eq 0 "$status" "exit status"
eq "launch output" "$out" "stdout"
has "$err" "started elsewhere"
case $err in *AWS_PROFILE*) fail "described a server it did not start" ;; *) ok ;; esac

t "--start-server when a request hangs"
touch "$STUB/server-down" "$STUB/probe-hangs"
CAO_CREW_SERVER_TIMEOUT=2 crew "$work/one/app" --start-server
eq 1 "$status" "exit status"
has "$err" "did not respond within 2 seconds"
sleep 1
for file in server-pid probe-pid; do
  if kill "$(cat "$STUB/$file")" 2>/dev/null; then fail "$file left running"; else ok; fi
done

t "--start-server when the server never responds"
touch "$STUB/server-down" "$STUB/server-hangs"
CAO_CREW_SERVER_TIMEOUT=2 crew "$work/one/app" --start-server
eq 1 "$status" "exit status"
has "$err" "did not respond within 2 seconds"
sleep 1
if kill "$(cat "$STUB/server-pid")" 2>/dev/null; then fail "server left running"; else ok; fi

t "--start-server with a remote host"
touch "$STUB/server-down"
CAO_API_HOST=cao.example.com crew "$work/one/app" --start-server
eq 1 "$status" "exit status"
has "$err" "CAO_API_HOST is 'cao.example.com'"
if [ -e "$STUB/server-pid" ]; then fail "started a server"; else ok; fi

t "install fails"
touch "$STUB/install-fails"
crew "$work/one/app"
eq 1 "$status" "exit status"
has "$err" "cao install failed"
eq "profile session install " "$(calls)" "calls"

t "not a git repo"
mkdir -p "$work/plain"
crew "$work/plain"
eq 1 "$status" "exit status"
has "$err" "not inside a git working tree"
crew "$work/plain" init
eq 1 "$status" "init exit status"
has "$err" "not inside a git working tree"

t "no profiles"
git init -q "$work/empty"
mkdir -p "$work/empty/sub"
crew "$work/empty"
eq 1 "$status" "exit status"
has "$err" "cao-crew init"
eq "" "$(calls)" "calls"

t "cao missing"
mkdir -p "$work/nocao"
for tool in git dirname; do ln -s "$(command -v "$tool")" "$work/nocao/$tool"; done
(cd "$work/one/app" && PATH=$work/nocao "$BASH" "$here/cao-crew") >"$work/out" 2>"$work/err"
eq 1 "$?" "exit status"
has "$(cat "$work/err")" "cao not found on PATH"

t "init creates a usable crew"
crew "$work/empty/sub" init
eq 0 "$status" "exit status"
eq "" "$(calls)" "calls"
starter=$(cat "$work/empty/.cao/agents/developer.md")
has "$starter" "provider: claude_code"
eq "developer.md reviewer.md supervisor.md " "$(cd "$work/empty/.cao/agents" && printf '%s ' *)" "files"
for stem in supervisor developer reviewer; do
  eq "$(cat "$here/examples/profiles/$stem.md")" "$(cat "$work/empty/.cao/agents/$stem.md")" \
    "starter $stem differs from the example"
done
crew "$work/empty"
eq 0 "$status" "launch exit status"
has "$(cat "$STUB/launch-args")" "-supervisor>"

t "init never overwrites"
crew "$work/empty" init
eq 1 "$status" "exit status"
has "$err" "already exists"
eq "$starter" "$(cat "$work/empty/.cao/agents/developer.md")" "profile content"
crew "$work/pair" init
eq 1 "$status" "exit status with other profiles present"
git init -q "$work/dangling"
mkdir -p "$work/dangling/.cao/agents"
ln -s "$work/dangling/target" "$work/dangling/.cao/agents/developer.md"
crew "$work/dangling" init
eq 1 "$status" "dangling symlink exit status"
if [ ! -e "$work/dangling/target" ]; then ok; else fail "wrote through a symlink"; fi

t "init rejects arguments"
crew "$work/dangling" init extra
eq 1 "$status" "exit status"

t "help"
crew "$work/plain" --help
eq 0 "$status" "exit status"
has "$out" "Usage:"

t "several profiles"
for stem in supervisor developer; do
  printf -- '---\nname: x\n---\n%s body\n' "$stem" | repo crew "$stem"
done
prefix=crew-$(crc "$work/crew")
crew "$work/crew" --headless hi
eq 0 "$status" "exit status"
eq "profile profile session install install launch " "$(calls)" "calls"
eq "<--agents>
<$prefix-supervisor>
<--headless>
<hi>" "$(cat "$STUB/launch-args")" "supervisor is the default"
for stem in supervisor developer; do
  installed=$(cat "$STUB/installed-$prefix-$stem.md")
  has "$installed" "name: $prefix-$stem
---
$stem body"
  has "$installed" "- developer: \`$prefix-developer\`
- supervisor: \`$prefix-supervisor\`"
done

t "--agents picks a profile"
crew "$work/crew" --headless --agents developer hi
eq "<--agents>
<$prefix-developer>
<--headless>
<hi>" "$(cat "$STUB/launch-args")" "launch arguments"
crew "$work/crew" --agents=developer -- --agents text
eq "<--agents>
<$prefix-developer>
<-->
<--agents>
<text>" "$(cat "$STUB/launch-args")" "launch arguments with ="

t "a repo profile wins over CAO's profile of the same name"
crew "$work/crew" --agents developer
eq "profile profile session install install launch " "$(calls)" "calls"
eq "<--agents>
<$prefix-developer>" "$(cat "$STUB/launch-args")" "launch arguments"

t "--agents falls back to CAO's own profiles"
crew "$work/crew" --agents reviewer
eq 0 "$status" "exit status"
eq "<--agents>
<reviewer>" "$(cat "$STUB/launch-args")" "launch arguments"
has "$err" "using CAO's own profile"

t "--agents errors"
crew "$work/crew" --agents ./nope.md
eq 1 "$status" "path exit status"
eq "" "$(calls)" "calls"
crew "$work/crew" --agents nope
eq 1 "$status" "exit status"
has "$err" "choose one with --agents: developer supervisor"
eq "profile " "$(calls)" "calls"
crew "$work/crew" --agents
eq 1 "$status" "missing value exit status"

t "several profiles without a supervisor"
simple_profile | repo pair developer
simple_profile | repo pair reviewer
crew "$work/pair"
eq 1 "$status" "exit status"
has "$err" "choose one with --agents: developer reviewer"
crew "$work/pair" --agents reviewer
eq 0 "$status" "exit status with --agents"

t "one bad profile stops all installs"
echo "no frontmatter" | repo pair zzz
crew "$work/pair" --agents reviewer
eq 1 "$status" "exit status"
has "$err" "zzz.md has no frontmatter"
eq "" "$(calls)" "calls"

# Create profile $2 in repo $1 with frontmatter line $3.
provider_profile() { printf -- '---\nname: x\n%s\n---\nbody\n' "$3" | repo "$1" "$2"; }

t "misspelled provider"
provider_profile badprov developer "provider: claud_code"
crew "$work/badprov"
eq 1 "$status" "exit status"
has "$err" "$work/badprov/.cao/agents/developer.md has an invalid provider: claud_code"
has "$err" "is not one of 'kiro_cli', 'claude_code'"
eq "" "$out" "stdout"
eq "profile install " "$(calls)" "calls"
if [ ! -e "$STUB/install-path" ]; then ok; else fail "installed a profile"; fi

t "leading space in a provider is kept"
provider_profile spaceprov developer 'provider: " claude_code"'
crew "$work/spaceprov"
eq 1 "$status" "exit status"
has "$err" "developer.md has an invalid provider:  claude_code"
eq " claude_code" "$(cat "$STUB/probes")" "probed values"
eq "profile install " "$(calls)" "calls"

t "misspelled provider in another profile stops all installs"
provider_profile badother developer "provider: claude_code"
provider_profile badother reviewer "provider: claud_code"
crew "$work/badother" --agents developer
eq 1 "$status" "exit status"
has "$err" "reviewer.md has an invalid provider: claud_code"
eq "profile install profile install " "$(calls)" "calls"
if [ ! -e "$STUB/install-path" ]; then ok; else fail "installed a profile"; fi

for line in "description: d" "provider:" 'provider: ""'; do
  t "no provider: $line"
  provider_profile noprov developer "$line"
  crew "$work/noprov"
  eq 0 "$status" "exit status"
  has "$err" "$work/noprov/.cao/agents/developer.md has no provider; CAO will use kiro_cli"
  eq "launch output" "$out" "stdout"
  eq "profile session install launch " "$(calls)" "calls"
done

for line in "provider: codex # or kiro_cli" 'provider: "codex"'; do
  t "valid provider: $line"
  provider_profile goodprov developer "$line"
  crew "$work/goodprov"
  eq 0 "$status" "exit status"
  eq "install chatter" "$err" "stderr"
  eq "codex" "$(cat "$STUB/probes")" "probed values"
done

for line in 'provider: ${MY_PROVIDER}' 'provider: $MY_PROVIDER'; do
  t "placeholder provider is not checked: $line"
  provider_profile varprov developer "$line"
  crew "$work/varprov"
  eq 0 "$status" "exit status"
  eq "install chatter" "$err" "stderr"
  eq "profile session install launch " "$(calls)" "calls"
done

t "a description that looks like a provider is ignored"
printf '  provider:     claud_code\n' >"$STUB/description"
crew "$work/goodprov"
eq 0 "$status" "exit status"
eq "codex" "$(cat "$STUB/probes")" "probed values"

for flag in show-fails show-empty; do
  t "an unreadable provider prints a note: $flag"
  touch "$STUB/$flag"
  crew "$work/badprov"
  eq 0 "$status" "exit status"
  eq "cao-crew: could not check the provider of $work/badprov/.cao/agents/developer.md
install chatter" "$err" "stderr"
  eq "launch output" "$out" "stdout"
  eq "profile session install launch " "$(calls)" "calls"
done

t "a shared provider is checked once"
provider_profile shared supervisor "provider: codex"
provider_profile shared developer "provider: claude_code"
provider_profile shared reviewer "provider: codex"
crew "$work/shared"
eq 0 "$status" "exit status"
eq "claude_code
codex" "$(cat "$STUB/probes")" "probed values"

for stem in "has space" dot.ted "$long$long$long-xx"; do
  t "bad profile file name: $stem"
  simple_profile | repo "bad/$stem" "$stem"
  crew "$work/bad/$stem"
  eq 1 "$status" "exit status"
  eq "" "$(calls)" "calls"
done

t "longest names fit CAO's limit"
simple_profile | repo "$long$long$long" "$long$long$long-x"
crew "$work/$long$long$long"
eq 0 "$status" "exit status"
name=$(installed_name)
if [ "${#name}" -le 64 ]; then ok; else fail "too long: $name"; fi

t "example profiles"
for stem in supervisor developer reviewer; do
  repo example "$stem" <"$here/examples/profiles/$stem.md"
done
crew "$work/example"
eq 0 "$status" "exit status"

t "skill"
eq "$(cat "$here/docs/profiles.md")" "$(cat "$here/skills/cao-crew/references/profiles.md")" \
  "references/profiles.md differs from docs/profiles.md"
# Agents find a skill by its frontmatter, and the name must match the folder.
eq "--- name: cao-crew" "$(sed -n 1,2p "$here/skills/cao-crew/SKILL.md" | paste -sd ' ' -)" "frontmatter"

t "install.sh"
out=$("$BASH" "$here/install.sh")
eq 0 "$?" "exit status"
has "$out" "not on your PATH"
if [ -x "$HOME/.local/bin/cao-crew" ]; then ok; else fail "not installed"; fi
out=$(PATH=$HOME/.local/bin:$PATH "$BASH" "$here/install.sh")
eq "Installed $HOME/.local/bin/cao-crew" "$out" "reinstall output"

printf '%d checks passed, %d failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
