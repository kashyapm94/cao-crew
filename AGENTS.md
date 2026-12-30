# AGENTS.md

`cao-crew` is a small bash wrapper around
[CLI Agent Orchestrator](https://github.com/awslabs/cli-agent-orchestrator) (CAO).
It installs the profiles in a repo's `.cao/agents/` under names unique to the
checkout, then launches one. See [README.md](README.md) for usage and how it works.

## Layout

- `cao-crew`: the whole tool, one self-contained script
- `install.sh`: copies `cao-crew` to `~/.local/bin`
- `examples/profiles/`: the profiles `cao-crew init` creates. The script has its
  own copies, so change both; a test checks that they match
- `docs/profiles.md`: reference for CAO profile parameters and tools; recheck it
  against CAO when the supported version changes
- `skills/cao-crew/`: a skill that teaches coding agents to use `cao-crew`. Update
  `SKILL.md` when the script's behavior or the supported CAO version changes.
  `references/profiles.md` is a copy of `docs/profiles.md`, so that the folder
  works on its own; change both. A test checks that they match
- `tests/run.sh`: tests, using a stubbed `cao`
- `tests/real-cao.sh`: checks against a real `cao`, in a temporary home folder. It
  never launches an agent
- `.github/workflows/ci.yml`: shellcheck, and the tests on Linux and macOS
- `.github/workflows/cao-release.yml`: daily, tests a CAO release that has been on
  PyPI for 5 days and opens an issue with the results. It takes the supported
  version from "Written against CAO" in the README

## Checks

Run both before committing:

```bash
tests/run.sh
shellcheck cao-crew install.sh tests/*.sh
```

Add or update a test for every behavior change. If you change how `cao-crew` uses
CAO, or the supported version, also run `tests/real-cao.sh` with that version.

## Rules

- Support bash 3.2 and both BSD and GNU tools. Avoid associative arrays,
  `mapfile`, `${var,,}`, `sed -i`, `readlink -f` and gawk-only features.
- Don't fork or vendor CAO, and don't change its global settings. Several repos
  must be able to share one `cao-server`.
- Don't assume CAO's flags or behavior. Check `cao <command> --help` and its
  [profile docs](https://github.com/awslabs/cli-agent-orchestrator/blob/main/docs/agent-profile.md).
- Don't run a real `cao launch`, directly or through `cao-crew`, without asking
  the user first. It starts an agent that can run commands.
- `cao-crew init` must never overwrite an existing profile.
- Keep the README's untrusted-repo warning and unofficial-project note.

## Easy to break

- CAO takes the profile name from the file name and accepts only
  `[A-Za-z0-9_-]{1,64}`. The temp file must be called `<name>.md`.
- Installed names differ from file names, so `name_table` tells agents the full
  names. Without it, `developer` means CAO's built-in profile.
- Changing how names are built orphans every profile already installed.
- `clean` deletes only what has a record in `<state>/cao-crew/profiles/`, written
  before `cao install`. A record must match the name built from its source.
- `exec` skips the EXIT trap, so clean up temp files before `exec cao launch`.
- `--start-server` must leave the server immune to Ctrl-C and a closed terminal,
  holding none of the caller's file descriptors or project variables. CAO and tmux
  pass the server's environment to sessions in every repo.
- Stdout is only for `cao launch` output. Send everything else to stderr.
