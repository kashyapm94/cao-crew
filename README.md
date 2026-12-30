# cao-crew

A small bash wrapper around [CLI Agent Orchestrator](https://github.com/awslabs/cli-agent-orchestrator) (CAO).
Keep agent profiles such as `developer.md` in `.cao/agents/` in each git repo,
then run `cao-crew` anywhere inside the repo to launch CAO with them.

> **Unofficial.** This project is not affiliated with, endorsed by or supported
> by AWS Labs or Amazon. It calls the `cao` command you install yourself and
> contains no CAO code.

> **Read `.cao/agents/` before running `cao-crew` in a repo you don't trust.**
> A profile is closer to a script than to a document. It chooses the agent's
> tools and instructions, and it can define MCP servers and hooks that run
> commands on your machine. CAO also fills in `${VAR}` placeholders from
> `~/.aws/cli-agent-orchestrator/.env`, so a profile can pick up values you
> stored there. `cao-crew` installs every profile before CAO asks you to
> confirm the launch, and it does not check the contents.

## Commands

| Command | What it does |
|---|---|
| **Set up** | |
| `uv tool install cli-agent-orchestrator` | Install CAO |
| See [Setup](#setup) | Install or update `cao-crew` |
| `cao-server` | Start the server that all your repos share |
| **In a repo** | |
| `cao-crew init` | Create starter supervisor, developer and reviewer profiles |
| `cao profile validate .cao/agents/developer.md` | Check a profile for mistakes |
| `cao-crew` | Install the repo's profiles and launch one |
| `cao-crew --agents developer` | Launch a specific profile |
| `cao-crew --start-server` | Start `cao-server` first if it isn't running, then launch |
| `cao-crew --headless --auto-approve "Run the tests"` | Run a task without attaching your terminal |
| **Running sessions** | |
| `cao session list` | List sessions from all repos |
| `cao session status <session>` | Show how a session is doing |
| `cao session send <session> "message"` | Send a session a message |
| `cao shutdown --session <session>` | Stop one session, without asking first |
| `cao shutdown --all` | Stop every session, **in all repos**, without asking first |
| **Clean up** | |
| `cao-crew clean` | Remove installed profiles whose source file is gone |
| `cao profile list` | List installed profiles |
| `cao profile remove <name>` | Remove an installed profile |

`cao` and `cao-server` belong to CAO. Add `--help` to any of their commands for
the options, or see the [CAO docs](https://github.com/awslabs/cli-agent-orchestrator#readme).

## Setup

You need macOS or Linux, bash 3.2 or later, git, CAO with its own
[prerequisites](https://github.com/awslabs/cli-agent-orchestrator#prerequisites),
and at least one agent CLI that CAO supports. Written against CAO 2.7.0.

`cao-crew` is a single script. Download it to `~/.local/bin`:

```bash
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/kashyapm94/cao-crew/main/cao-crew -o ~/.local/bin/cao-crew
chmod +x ~/.local/bin/cao-crew
```

If your shell can't find `cao-crew`, add this line to your shell profile, such as
`~/.zshrc` or `~/.bashrc`, and open a new terminal:

```bash
export PATH="$HOME/.local/bin:$PATH"
```

To update, run the `curl` command again. To uninstall, delete
`~/.local/bin/cao-crew`.

If you have a clone of this repo, `./install.sh` copies the script to the same
place. Run it again after pulling.

## Usage

Start the CAO server once, in its own terminal. All your repos can share it.

```bash
cao-server
```

Or let `cao-crew --start-server` start it in the background when it isn't
running. It prints the process ID, the log file and the command to stop it. The
log is `~/.local/state/cao-crew/server.log`, or under `$XDG_STATE_HOME` if you
set that. The server keeps running after the session ends, because other repos
may be using it. To give it options such as `--terminal`, start it yourself.

CAO passes some of the server's environment, such as `AWS_*` variables, to
sessions in every repo. So that one repo's credentials don't reach another,
`--start-server` gives the server only machine settings, such as `PATH`, `HOME`
and proxies, and CAO's own. Pass anything else to the session that needs it:

```bash
cao-crew --start-server --env AWS_PROFILE=dev
```

Use `--env` for names and settings rather than secrets, since other users of the
machine may be able to see command arguments. Variables set in your shell's
startup files still reach sessions as usual.

Two things can still carry over between repos: `PATH`, including an active
virtual environment, and the environment of a tmux server that was already
running. If you run `cao-server` yourself, start it from a shell without
project variables.

In any repo:

```bash
cao-crew init   # once: create starter profiles in .cao/agents/
cao-crew        # install the repo's profiles and launch one
```

`init` creates a `supervisor` that delegates to a `developer` and a `reviewer`.
It stops without changing anything if the repo already has a profile.

`cao-crew` launches the only profile, or `supervisor` if there are several. If
there are several and none is called `supervisor`, you have to choose one. For a
small task, a single agent is quicker and uses fewer tokens. Choose by file name:

```bash
cao-crew --agents developer
```

This repo's profiles take priority. If the name isn't in `.cao/agents/`,
`cao-crew` uses CAO's own profile of that name and says so. Plain `cao launch`
doesn't look in `.cao/agents/`, so use `cao-crew` to get the repo's version.

Other arguments go to `cao launch`, which runs from the repo root:

```bash
cao-crew --auto-approve
cao-crew --headless --auto-approve "Run the tests"
```

See `cao launch --help` for the options. `cao-crew --help` shows this wrapper's
own help.

If CAO listens on a different address, set `CAO_API_HOST` and `CAO_API_PORT` as
you would for `cao` itself. `--start-server` only starts a server on `127.0.0.1` or
`localhost`.

## Profiles

Each `.md` file in `.cao/agents/` is a normal
[CAO agent profile](https://github.com/awslabs/cli-agent-orchestrator/blob/main/docs/agent-profile.md):
YAML frontmatter, then the agent's instructions. Commit them with the repo.

**[Profile reference](docs/profiles.md)** lists every parameter and every
`allowedTools` entry.

```text
your-repo/
└── .cao/
    └── agents/
        ├── supervisor.md
        ├── developer.md
        └── reviewer.md
```

- File names may use letters, digits, `_` and `-`, up to 32 characters before
  `.md`. Every `.md` file in the folder must have frontmatter.
- `provider` picks the agent CLI, such as `claude_code`, `codex` or `kiro_cli`.
  `cao-crew init` sets it to `claude_code`. If any profile has a misspelled one,
  `cao-crew` stops before installing anything and shows the valid values (`$VAR`
  values are not checked). If it is missing, CAO uses `kiro_cli` and `cao-crew`
  prints a note.
- `role` or `allowedTools` controls tool access. See the
  [list of tools](docs/profiles.md#tools-allowedtools).
- `name` is replaced on every run, so its value doesn't matter.

Set the provider in the profile rather than passing `--provider`. The argument
reaches only `cao launch`, and some CLIs, including Kiro, need files that
`cao install` writes for the chosen provider.

[examples/profiles](examples/profiles) shows the profiles that `init` creates.

### Delegating between profiles

Instructions can use short names such as `developer`. CAO needs the full
installed name, so when a repo has several profiles, `cao-crew` adds a list of
them to the end of each installed copy and says that they take priority. CAO
does not enforce this; it relies on the agent following the list. If a repo has
no profile called `developer`, that name means CAO's built-in one.

## Agent skill

[skills/cao-crew](skills/cao-crew/SKILL.md) teaches a coding agent to write
profiles for your project and to run and manage sessions. Ask it to "set up a cao
crew for this repo", and it asks what you need before it writes them. It also
tells the agent to read the profiles and ask you before a launch, but nothing
enforces that.

To install or update it for Claude Code, run this from a clone of this repo:

```bash
mkdir -p ~/.claude/skills/cao-crew
cp -R skills/cao-crew/. ~/.claude/skills/cao-crew/
```

For other agents, copy the folder to wherever they load skills from. You still
need `cao-crew` and CAO; see [Setup](#setup).

## What a session looks like

With the starter profiles:

1. `cao-crew` opens a session with the supervisor. The other agents aren't
   running yet.
2. You give the supervisor a task.
3. It asks CAO to start the developer, who writes the code and runs the tests.
4. It asks the reviewer to check the result, and sends any problems back to the
   developer.
5. It reports what changed and what is still open.

```text
You → Supervisor → Developer (writes code)
                 → Reviewer  (checks it)
You ← Supervisor (final report)
```

## How it works

1. Finds the repo root with git.
2. Names each profile after the folder, a checksum of the full path and the
   profile's file name, such as `my-app-2867951296-developer`. Clones and
   worktrees each get their own, and two repos can each have a `developer`.
3. Writes temporary copies with those names, runs `cao install` on each and
   deletes the copies. It records each name, source file and provider in
   `~/.local/state/cao-crew/profiles`, or under `$XDG_STATE_HOME`.
4. Runs `cao launch --agents <name>` from the repo root.

Profiles are reinstalled on every run, so edits apply to the next launch. The
files in your repo and CAO's settings are not changed.

`cao install` keeps its own copies in `~/.aws/cli-agent-orchestrator`, because
CAO launches profiles from there. Edit the ones in your repo, not those.

Deleting or renaming a profile, or moving or deleting a checkout, leaves the old
copy installed. `cao-crew clean` lists those and deletes them if you agree. It
works from any folder and needs no server, only a terminal to ask you on.

- Run it with the same `CAO_HOME_DIR`, `CAO_AGENTS_DIR` and `XDG_STATE_HOME` as
  you launch with. If it finds none of a profile's files, it keeps the record and
  exits with status 1. If it warns that a Kiro file may be in another
  `CAO_AGENTS_DIR`, delete that file, or CAO may refuse to install the name again.
- A checkout on a drive that isn't mounted, or switched to a branch without the
  profiles, also makes them look deleted. If you delete them, the next launch
  with the profiles back installs them again.
- An `agent.<name>` entry that CAO added to `~/.aws/opencode/opencode.json` for
  OpenCode stays.
- If you moved CAO's `agents.dirs.cao_installed` folder, it tells you which files
  to delete there.

It only knows profiles installed since `cao-crew` started recording them. Remove
older leftovers by hand: find them with `cao profile list`, run
`cao profile remove <name>`, then delete
`~/.aws/cli-agent-orchestrator/agent-context/<name>.md` and any file written for
the provider, such as `~/.kiro/agents/<name>.json`.

## Development

```bash
tests/run.sh                                  # uses a stubbed cao
shellcheck cao-crew install.sh tests/*.sh
```

The tests need `python3`. `tests/real-cao.sh` checks installs and `clean` against
the CAO you have installed, in a temporary home folder and without launching an
agent.

When a new CAO release has been on PyPI for 5 days, a
[workflow](.github/workflows/cao-release.yml) tests it and opens an issue with the
results. To test a version sooner, start the workflow by hand.

## License

[Apache-2.0](LICENSE)
