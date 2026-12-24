# cao-crew

A small bash wrapper around [CLI Agent Orchestrator](https://github.com/awslabs/cli-agent-orchestrator) (CAO).
Keep a `cao-agent.md` at the root of each git repo, then run `cao-crew` anywhere
inside the repo to launch CAO with that profile.

> **Unofficial.** This project is not affiliated with, endorsed by or supported
> by AWS Labs or Amazon. It calls the `cao` command you install yourself and
> contains no CAO code.

> **Read `cao-agent.md` before running `cao-crew` in a repo you don't trust.**
> A profile is closer to a script than to a document. It chooses the agent's
> tools and instructions, and it can define MCP servers and hooks that run
> commands on your machine. CAO also fills in `${VAR}` placeholders from
> `~/.aws/cli-agent-orchestrator/.env`, so a profile can pick up values you
> stored there. `cao-crew` installs the profile before CAO asks you to confirm
> the launch, and it does not check the contents.

## Setup

You need macOS or Linux, bash 3.2 or later, git, CAO with its own
[prerequisites](https://github.com/awslabs/cli-agent-orchestrator#prerequisites),
and at least one agent CLI that CAO supports. Written against CAO 2.6.0.

From a clone of this repo:

```bash
./install.sh
```

This copies `cao-crew` to `~/.local/bin` and tells you if that directory is not
on your `PATH`. Delete `~/.local/bin/cao-crew` to uninstall.

## Usage

Start the CAO server once, in its own terminal. All your repos can share it.

```bash
cao-server
```

In any repo:

```bash
cao-crew init   # once: create a starter cao-agent.md; never overwrites one
cao-crew        # install the profile and launch it
```

Other arguments go to `cao launch`, which runs from the repo root:

```bash
cao-crew --auto-approve
cao-crew --headless --auto-approve "Run the tests"
```

See `cao launch --help` for the options. `cao-crew --help` shows this wrapper's
own help.

If CAO listens on a different address, set `CAO_API_HOST` and `CAO_API_PORT` as
you would for `cao` itself.

## The profile

`cao-agent.md` is a normal
[CAO agent profile](https://github.com/awslabs/cli-agent-orchestrator/blob/main/docs/agent-profile.md):
YAML frontmatter, then the agent's instructions. It must have frontmatter.

- `provider` picks the agent CLI, such as `claude_code`, `codex` or `kiro_cli`.
  `cao-crew init` sets it to `claude_code`. CAO uses `kiro_cli` if it is missing, and also if it is misspelled, so look
  for an "invalid provider" warning. `cao install --help` lists valid values.
- `role` or `allowedTools` controls tool access.
- `name` is replaced on every run, so its value doesn't matter.

Set the provider in the profile rather than passing `--provider`. The argument
reaches only `cao launch`, and some CLIs, including Kiro, need files that
`cao install` writes for the chosen provider.

[examples/cao-agent.md](examples/cao-agent.md) is a supervisor that delegates to
CAO's built-in `developer` and `reviewer` agents. Install those two first with
`cao install <name> --provider <provider>`.

## How it works

1. Finds the repo root with git.
2. Builds a name from the folder name and a checksum of the full path, such as
   `my-app-2867951296`. Clones and worktrees each get their own.
3. Writes a temporary copy of the profile with that name, runs `cao install` on
   it and deletes the copy.
4. Runs `cao launch --agents <name>` from the repo root.

The profile is reinstalled on every run, so edits apply to the next launch.
Your `cao-agent.md` and CAO's settings are not changed.

Moving or deleting a checkout leaves its old profile installed. Find it with
`cao profile list` and remove it with `cao profile remove <name>`. That removes
CAO's stored profile only; files written for the provider, such as
`~/.kiro/agents/<name>.json`, have to be deleted by hand.

## Development

```bash
tests/run.sh                                  # uses a stubbed cao
shellcheck cao-crew install.sh tests/run.sh
```

## License

[Apache-2.0](LICENSE)
