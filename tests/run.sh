#!/usr/bin/env bash
# Tests for cao-crew and install.sh, using a stubbed `cao`. No real CAO needed.
# shellcheck disable=SC2016 # stub scripts and profiles contain literal $ signs
set -uo pipefail

here=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/cao-crew-tests.XXXXXX") || exit 1
work=$(cd -- "$work" && pwd -P) # macOS: /var is a symlink
trap 'rm -rf -- "$work"' EXIT

unset GIT_DIR GIT_WORK_TREE CAO_API_HOST CAO_API_PORT XDG_STATE_HOME
unset CAO_HOME_DIR CAO_AGENTS_DIR # they would point `clean` at real folders
# For a pseudo-terminal. Found before HOME changes, in case python3 is a shim.
python=$(python3 -c 'import sys; print(sys.executable)') || exit 1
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
  config)
    [ "$2 $3" = "get agents.dirs" ] || exit 2
    if [ -e "$STUB/agent-dirs" ]; then
      cat "$STUB/agent-dirs"
    else
      printf '{"kiro_cli": "/k", "cao_installed": "%s/agent-context"}\n' \
        "${CAO_HOME_DIR:-$HOME/.aws/cli-agent-orchestrator}"
    fi ;;
  profile)
    if [ "$2" = remove ]; then
      [ "$#" -eq 4 ] && [ "$3" = --yes ] || exit 2
      echo "remove chatter"
      [ ! -e "$STUB/remove-fails" ] || exit 1
      # $STUB/cao-home stands in for CAO expanding a "~" in CAO_HOME_DIR.
      home=$(cat "$STUB/cao-home" 2>/dev/null || echo "${CAO_HOME_DIR:-$HOME/.aws/cli-agent-orchestrator}")
      store=$home/agent-store
      [ -f "$store/$4.md" ] || exit 1
      rm -f -- "${store:?}/${4:?}.md"
      exit
    fi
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

# `cao-crew clean` in a folder outside git, answering $1; sets $status, $out, $err.
clean() {
  (cd -- "$work/plain" &&
    exec "$python" -I "$here/tests/pty.py" "$work/out" "$1" "$BASH" "$here/cao-crew" clean) >"$work/err"
  status=$?
  out=$(cat "$work/out") err=$(cat "$work/err")
}
records() { printf '%s\n' "$XDG_STATE_HOME/cao-crew/profiles"; }
cao_dir() { printf '%s\n' "${CAO_HOME_DIR:-$HOME/.aws/cli-agent-orchestrator}"; }
# Every file that installing profile $1 can write.
artifacts() {
  printf '%s\n' "$(cao_dir)/agent-store/$1.md" "$(cao_dir)/agent-context/$1.md" \
    "${CAO_AGENTS_DIR:-$HOME/.kiro/agents}/$1.json" \
    "$HOME/.copilot/agents/$1.agent.md" "$HOME/.aws/opencode/agents/$1.md"
}
make_artifacts() {
  local file
  while IFS= read -r file; do
    mkdir -p -- "${file%/*}"
    echo x >"$file"
  done < <(artifacts "$1")
}
# Expect $2 (all or none) of profile $1's files and record to exist.
expect_files() {
  local file found=0 total=0
  while IFS= read -r file; do
    total=$((total + 1))
    [ ! -e "$file" ] || found=$((found + 1))
  done < <(artifacts "$1" && { [ "${3-}" = unrecorded ] || printf '%s\n' "$(records)/$1"; })
  [ "$2" = all ] || total=0
  eq "$total" "$found" "files of $1"
}
# Start a `clean` test with its own records and a launched, then deleted,
# checkout; sets $gone to its profile's name.
deleted_checkout() {
  t "$1"
  export XDG_STATE_HOME="$work/state/$1"
  simple_profile | repo "clean/$1"
  crew "$work/clean/$1"
  gone=$(installed_name)
  make_artifacts "$gone"
  rm -rf -- "${work:?}/clean/${1:?}"
}

t "record written at launch"
export XDG_STATE_HOME="$work/state/record dir"
provider_profile "record/My Repo" developer "provider: codex"
provider_profile "record/My Repo" reviewer "description: d"
provider_profile "record/My Repo" supervisor 'provider: ${P}'
crew "$work/record/My Repo"
prefix=My-Repo-$(crc "$work/record/My Repo")
for pair in developer:codex reviewer:kiro_cli 'supervisor:${P}'; do
  eq "${pair#*:}
$work/record/My Repo/.cao/agents/${pair%%:*}.md" "$(cat "$(records)/$prefix-${pair%%:*}")" "record"
done
eq "$prefix-developer $prefix-reviewer $prefix-supervisor " \
  "$(cd "$(records)" && shopt -s dotglob && printf '%s ' *)" "record files"
touch "$STUB/show-fails"
crew "$work/record/My Repo"
eq unknown "$(head -n 1 "$(records)/$prefix-developer")" "unreadable provider"

t "a failed install is still recorded"
export XDG_STATE_HOME="$work/state/failed"
touch "$STUB/install-fails"
crew "$work/one/app"
if [ -f "$(records)/app-$(crc "$work/one/app")-developer" ]; then ok; else fail "no record"; fi

t "unwritable record location"
: >"$work/state/a-file"
XDG_STATE_HOME=$work/state/a-file crew "$work/one/app"
eq 0 "$status" "exit status"
eq "launch output" "$out" "stdout"
has "$err" "could not record app-$(crc "$work/one/app")-developer"

t "a failed cleanup of the record's temp file only warns"
export XDG_STATE_HOME="$work/state/stuck-tmp"
mkdir -p "$work/badfs"
printf '#!/bin/sh\nexit 1\n' >"$work/badfs/mv"
printf '#!/bin/sh\ncase $* in */.tmp.*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v rm)" \
  >"$work/badfs/rm"
chmod +x "$work/badfs/mv" "$work/badfs/rm"
PATH=$work/badfs:$PATH crew "$work/one/app"
eq 0 "$status" "exit status"
eq "launch output" "$out" "stdout"
has "$err" "could not record"

t "a directory in place of a record"
export XDG_STATE_HOME="$work/state/dir-record"
mkdir -p "$(records)/app-$(crc "$work/one/app")-developer"
crew "$work/one/app"
eq 0 "$status" "exit status"
has "$err" "could not record"

t "clean removes what is gone and nothing else"
export XDG_STATE_HOME="$work/state/main"
for stem in deleted renamed kept; do
  simple_profile | repo "clean/My Repo" "$stem"
done
crew "$work/clean/My Repo" --agents kept
simple_profile | repo "clean/gone"$'\e'"dir"
crew "$work/clean/gone"$'\e'"dir"
gone=$(installed_name)
prefix=My-Repo-$(crc "$work/clean/My Repo")
for name in "$prefix-deleted" "$prefix-renamed" "$prefix-kept" "$gone"; do
  make_artifacts "$name"
done
for name in "$prefix-deletedx" "$prefix-delete"; do make_artifacts "$name"; done
rm -f -- "${work:?}/clean/My Repo/.cao/agents/deleted.md"
mv "$work/clean/My Repo/.cao/agents/renamed.md" "$work/clean/My Repo/.cao/agents/new.md"
rm -rf -- "${work:?}/clean/gone"$'\e'"dir"
: >"$(records)/.tmp.leftover"
rm -f -- "${STUB:?}/calls"
touch "$STUB/server-down"

# Nothing is deleted without a yes.
for answer in n "" EOF maybe; do
  clean "$answer"
  eq 0 "$status" "exit status for '$answer'"
  has "$err" "nothing was deleted"
done
crew "$work/plain" clean </dev/null
eq 1 "$status" "exit status without a terminal"
has "$err" "needs a terminal"
eq "" "$out" "stdout without a terminal"
for name in "$prefix-deleted" "$prefix-renamed" "$prefix-kept" "$gone"; do
  expect_files "$name" all
done
eq "" "$(calls)" "calls before confirming"

clean y
eq 0 "$status" "exit status"
eq "" "$out" "stdout"
has "$err" "$prefix-deleted (provider: kiro_cli)"
has "$err" "was: $(printf '%q' "$work/clean/My Repo/.cao/agents/renamed.md")"
has "$err" "remove chatter"
case $err in *$'\e'*) fail "printed a control character" ;; *) ok ;; esac
case $err in *"$prefix-kept"* | *warning* | *"bad record"*) fail "unexpected output: $err" ;; *) ok ;; esac
for name in "$prefix-deleted" "$prefix-renamed" "$gone"; do expect_files "$name" none; done
expect_files "$prefix-kept" all
for name in "$prefix-deletedx" "$prefix-delete"; do expect_files "$name" all unrecorded; done
eq "config profile profile profile " "$(calls)" "calls"
clean y
eq 0 "$status" "exit status with nothing to clean"
has "$err" "nothing to clean"

t "clean with no records"
XDG_STATE_HOME=$work/state/none crew "$work/plain" clean </dev/null
eq 0 "$status" "exit status"
has "$err" "nothing to clean"
eq "" "$out" "stdout"

t "clean rejects arguments"
crew "$work/plain" clean --yes
eq 1 "$status" "exit status"
has "$err" "clean takes no arguments"

t "clean without cao"
(cd "$work/plain" && PATH=$work/nocao "$BASH" "$here/cao-crew" clean) >"$work/out" 2>"$work/err"
eq 1 "$?" "exit status"
has "$(cat "$work/err")" "cao not found on PATH"

t "bad records delete nothing"
export XDG_STATE_HOME="$work/state/bad"
simple_profile | repo clean/live
crew "$work/clean/live"
live=$(installed_name)
make_artifacts "$live"
missing=$work/clean/missing/.cao/agents/developer.md
# A damaged source must not make a live profile look deleted.
printf 'codex\n%s' "$missing" >"$(records)/$live"
printf 'codex\n%s' "$missing" >"$(records)/a..b"
printf 'codex\n%s' "$missing" >"$(records)/other-1-developer"
printf 'codex\nclean/.cao/agents/developer.md' >"$(records)/relative"
printf 'codex\n%s' "$work/clean/missing/developer.md" >"$(records)/elsewhere"
printf 'no second line' >"$(records)/short"
mkdir "$(records)/folder"
clean y
eq 0 "$status" "exit status"
for name in "$live" a..b other-1-developer relative elsewhere short folder; do
  has "$err" "bad record: $(printf '%q' "$(records)/$name")"
done
has "$err" "nothing to clean"
expect_files "$live" all

deleted_checkout "a failed removal can be retried"
first=$gone
simple_profile | repo clean/second
crew "$work/clean/second"
second=$(installed_name)
make_artifacts "$second"
rm -rf -- "${work:?}/clean/second"
touch "$STUB/remove-fails"
clean y
eq 1 "$status" "exit status"
has "$err" "could not remove all of $first"
has "$err" "could not remove all of $second"
for name in "$first" "$second"; do
  if [ -f "$(records)/$name" ]; then ok; else fail "record of $name lost"; fi
  if [ -f "$(cao_dir)/agent-context/$name.md" ]; then ok; else fail "context copy of $name lost"; fi
done
rm -f -- "${STUB:?}/remove-fails"
clean yes
eq 0 "$status" "retry exit status"
expect_files "$first" none
expect_files "$second" none

deleted_checkout "a file that can't be deleted keeps the record"
rm -f -- "${HOME:?}/.kiro/agents/${gone:?}.json"
mkdir "$HOME/.kiro/agents/$gone.json"
clean y
eq 1 "$status" "exit status"
if [ -f "$(records)/$gone" ]; then ok; else fail "record lost"; fi
if [ -f "$(cao_dir)/agent-context/$gone.md" ]; then ok; else fail "context copy lost"; fi
rmdir "$HOME/.kiro/agents/$gone.json"
# The store copy is gone by now, so CAO would fail if asked to remove it again.
rm -f -- "${STUB:?}/calls"
clean y
eq 0 "$status" "retry exit status"
eq "config " "$(calls)" "calls"
expect_files "$gone" none

deleted_checkout "a checkout that comes back during the prompt is kept"
ON_PROMPT="mkdir -p '$work/clean/$current/.cao/agents' && touch '$work/clean/$current/.cao/agents/developer.md'" \
  clean y
eq 0 "$status" "exit status"
has "$err" "its source file is back"
expect_files "$gone" all

deleted_checkout "a moved context folder is reported"
printf '{"cao_installed": "/somewhere else"}\n' >"$STUB/agent-dirs"
clean y
eq 0 "$status" "exit status"
has "$err" "delete /somewhere else/$gone.md by hand"
expect_files "$gone" none

deleted_checkout "a context path with escapes counts as unreadable"
printf '%s\n' '{"cao_installed": "/home/jos\u00e9/agent-context"}' >"$STUB/agent-dirs"
clean y
eq 0 "$status" "exit status"
has "$err" "could not read CAO's agents.dirs.cao_installed"
case $err in *"delete /home"*) fail "false warning: $err" ;; *) ok ;; esac

deleted_checkout "another spelling of the context folder is the same folder"
printf '{"cao_installed": "%s/./agent-context"}\n' "$(cao_dir)" >"$STUB/agent-dirs"
clean y
eq 0 "$status" "exit status"
case $err in *warning*) fail "unexpected warning: $err" ;; *) ok ;; esac

deleted_checkout "a dangling symlink as source keeps the profile"
mkdir -p "$work/clean/$current/.cao/agents"
ln -s "$work/nowhere" "$work/clean/$current/.cao/agents/developer.md"
clean y
eq 0 "$status" "exit status"
has "$err" "nothing to clean"
expect_files "$gone" all

deleted_checkout "no prompt unless stderr is a terminal"
(cd -- "$work/plain" &&
  exec "$python" -I "$here/tests/pty.py" "$work/out" y "$BASH" -c 'exec "$0" "$1" clean 2>"$2"' \
    "$BASH" "$here/cao-crew" "$work/stderr") >"$work/err"
eq 1 "$?" "exit status"
has "$(cat "$work/stderr")" "needs a terminal"
expect_files "$gone" all

# The store and context copies only, as for most providers, plus Kiro's file.
deleted_checkout "no files found keeps the record"
rm -f -- "${HOME:?}/.copilot/agents/${gone:?}.agent.md" "${HOME:?}/.aws/opencode/agents/${gone:?}.md"
CAO_HOME_DIR=$work/other-home CAO_AGENTS_DIR=$work/other-agents clean y
eq 1 "$status" "exit status"
has "$err" "no files found for $gone"
has "$err" "CAO_HOME_DIR and CAO_AGENTS_DIR used at launch"
has "$err" "delete $(printf '%q' "$(records)/$gone")"
case $err in *"removed $gone"*) fail "claimed removal" ;; *) ok ;; esac
if [ -f "$(records)/$gone" ]; then ok; else fail "record lost"; fi
clean y
eq 0 "$status" "retry exit status"
expect_files "$gone" none

deleted_checkout "a Kiro file in another CAO_AGENTS_DIR is reported"
CAO_AGENTS_DIR=$work/other-agents clean y
eq 0 "$status" "exit status"
has "$err" "$gone.json not found; it may be in another CAO_AGENTS_DIR"
has "$err" "removed $gone"

t "a deleted checkout behind a parent symlink is cleaned"
export XDG_STATE_HOME="$work/state/linked"
simple_profile | repo linked/parent/app
crew "$work/linked/parent/app"
linked=$(installed_name)
make_artifacts "$linked"
mv "$work/linked/parent" "$work/linked/moved"
ln -s "$work/linked/moved" "$work/linked/parent"
rm -rf -- "${work:?}/linked/moved/app"
clean y
eq 0 "$status" "exit status"
expect_files "$linked" none

# Root can search and read anything.
if [ "$(id -u)" -ne 0 ]; then
  t "a source that can't be checked keeps the profile"
  export XDG_STATE_HOME="$work/state/locked"
  simple_profile | repo locked/parent/app
  crew "$work/locked/parent/app"
  locked=$(installed_name)
  make_artifacts "$locked"
  chmod 000 "$work/locked/parent"
  clean y
  chmod 755 "$work/locked/parent"
  eq 0 "$status" "exit status"
  has "$err" "cannot check"
  has "$err" "nothing to clean"
  expect_files "$locked" all

  t "a parent symlink that can't be followed keeps the profile"
  export XDG_STATE_HOME="$work/state/locked-link"
  simple_profile | repo locked-link/parent/app
  crew "$work/locked-link/parent/app"
  locked=$(installed_name)
  make_artifacts "$locked"
  mkdir "$work/locked-link/vault"
  mv "$work/locked-link/parent" "$work/locked-link/vault/parent"
  ln -s "$work/locked-link/vault/parent" "$work/locked-link/parent"
  chmod 000 "$work/locked-link/vault"
  clean y
  chmod 755 "$work/locked-link/vault"
  eq 0 "$status" "exit status"
  has "$err" "cannot check"
  has "$err" "nothing to clean"
  expect_files "$locked" all

  # No apostrophe in this name: ON_PROMPT quotes it.
  deleted_checkout "a source locked during the prompt is kept"
  ON_PROMPT="mkdir -p '$work/clean/$current' && chmod 000 '$work/clean/$current'" clean y
  chmod 755 "$work/clean/$current"
  eq 0 "$status" "exit status"
  has "$err" "cannot check"
  expect_files "$gone" all

  t "unreadable records"
  export XDG_STATE_HOME="$work/state/unreadable"
  mkdir -p "$(records)"
  chmod 000 "$(records)"
  crew "$work/plain" clean </dev/null
  chmod 755 "$(records)"
  eq 1 "$status" "exit status"
  has "$err" "cannot read"
fi

export CAO_HOME_DIR="$work/cao home" CAO_AGENTS_DIR="$work/kiro agents"
deleted_checkout "CAO_HOME_DIR and CAO_AGENTS_DIR"
clean y
eq 0 "$status" "exit status"
case $err in *warning*) fail "unexpected warning: $err" ;; *) ok ;; esac
expect_files "$gone" none
unset CAO_AGENTS_DIR
export CAO_HOME_DIR="$HOME/tilde-cao"
deleted_checkout "CAO_HOME_DIR with a tilde and spaces around it"
echo "$HOME/tilde-cao" >"$STUB/cao-home"
CAO_HOME_DIR='  ~/tilde-cao ' clean y
eq 0 "$status" "exit status"
expect_files "$gone" none
unset CAO_HOME_DIR XDG_STATE_HOME

t "supported CAO version"
# The release workflow reads the README's version, so the others must match it.
versions=$(cd "$here" && sed -nE 's/.*([Ww]ritten|checked) against CAO ([0-9.]*[0-9]).*/\2/p' \
  README.md docs/profiles.md skills/cao-crew/SKILL.md)
eq 3 "$(printf '%s\n' "$versions" | grep -c .)" "mentions"
eq 1 "$(printf '%s\n' "$versions" | sort -u | grep -c .)" "different versions"

# Print the release to test, given the supported version and "version:days old"
# pairs, where a trailing "y" means yanked.
release() {
  printf 'Written against CAO %s.\n' "$1" >"$work/readme"
  shift
  "$python" -I -c '
import datetime, json, sys
now = datetime.datetime.now(datetime.timezone.utc)
releases = {}
for arg in sys.argv[1:]:
    version, days = arg.split(":")
    when = now - datetime.timedelta(days=float(days.rstrip("y")))
    file = {"upload_time_iso_8601": when.isoformat(), "yanked": days.endswith("y")}
    releases[version] = [file]
json.dump({"releases": {**releases, "9.9.9": []}}, sys.stdout)' "$@" |
    "$python" -I "$here/.github/scripts/find-release.py" "$work/readme"
}

t "find-release.py"
eq "" "$(release 2.7.0 2.6.0:30 2.7.0:20)" "up to date"
eq 2.8.0 "$(release 2.7.0 2.7.0:20 2.8.0:5.1)" "old enough"
eq "" "$(release 2.7.0 2.7.0:20 2.8.0:4.9)" "too new"
eq 2.8.0 "$(release 2.7.0 2.8.0:9 2.9.0:1)" "newest that is old enough"
eq 2.10.0 "$(release 2.7.0 2.10.0:8 2.9.0:9)" "numeric order"
eq "" "$(release 2.7.0 2.8.0:9y 2.8.0rc1:9 2.8.0.dev1:9)" "yanked and pre-releases"
eq "" "$(release 2.7.0 2.6.1:9)" "patch for an older version"
echo "no version" >"$work/readme"
if echo '{"releases": {}}' | "$python" -I "$here/.github/scripts/find-release.py" "$work/readme" 2>/dev/null; then
  fail "accepted a README without a version"
else ok; fi

t "install.sh"
out=$("$BASH" "$here/install.sh")
eq 0 "$?" "exit status"
has "$out" "not on your PATH"
if [ -x "$HOME/.local/bin/cao-crew" ]; then ok; else fail "not installed"; fi
out=$(PATH=$HOME/.local/bin:$PATH "$BASH" "$here/install.sh")
eq "Installed $HOME/.local/bin/cao-crew" "$out" "reinstall output"

printf '%d checks passed, %d failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
