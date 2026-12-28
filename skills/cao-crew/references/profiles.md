# Profile reference

What you can put in a `.cao/agents/*.md` file. These settings belong to CAO,
not to `cao-crew`, and were checked against CAO 2.7.0. For newer versions, see CAO's
[profile](https://github.com/awslabs/cli-agent-orchestrator/blob/main/docs/agent-profile.md)
and [tool restriction](https://github.com/awslabs/cli-agent-orchestrator/blob/main/docs/tool-restrictions.md)
docs.

- [Example](#example)
- [Tools: `allowedTools`](#tools-allowedtools)
- [Roles](#roles)
- [All parameters](#all-parameters)

## Example

```markdown
---
name: reviewer
description: Reviews changes in this repository
provider: claude_code
model: opus
allowedTools: ["fs_read", "fs_list", "execute_bash"]
claudeConfig:
  effort: high
---

You review changes in this repository. You do not edit code.
```

The settings between the `---` lines are the frontmatter. Everything below is the
agent's instructions (its system prompt).

Check a profile before launching it:

```bash
cao profile validate .cao/agents/reviewer.md
```

This reports misspelled parameters as errors.

## Tools: `allowedTools`

A list of what the agent may use. It replaces the defaults from `role`.

| Tool | What it allows | Claude Code tools |
|---|---|---|
| `fs_read` | Read files | `Read`, `LSP` |
| `fs_list` | List and search files | `Glob`, `Grep` |
| `fs_write` | Create and edit files | `Edit`, `Write`, `NotebookEdit` |
| `fs_*` | All three of the above | All of the above |
| `execute_bash` | Run shell commands and native subagents. **A shell can also write files and reach the network**, even without `fs_write` or `web_fetch` | `Bash`, `Agent`, `Monitor` and related tools |
| `web_fetch` | Fetch URLs and search the web | `WebFetch`, `WebSearch` |
| `@cao-mcp-server` | CAO's own tools: delegate to other agents (`handoff`, `assign`), memory and workflows | CAO MCP tools |
| `@cao-ops-mcp-server` | Control CAO itself: launch and stop sessions, install profiles. Not included in `@cao-mcp-server` | CAO operations MCP tools |
| `discovery` | Find sibling agents and update their shared metadata (`list_siblings`, `update_metadata`) | CAO MCP tools |
| `@<server>` | Use an MCP server declared in `mcpServers`, by its key | That server's tools |
| `@builtin` | Nothing by itself. It appears in the role defaults for readability | None |
| `*` | Everything, with no restrictions | All tools |

Good to know:

- **MCP servers need both steps.** `mcpServers` sets a server up and, for
  `@cao-mcp-server`, `@cao-ops-mcp-server` and `discovery`, provides the tools.
  If you also set `allowedTools`, add `@<server>` to it. With only a `role`, or
  neither, CAO adds the servers you declare for you.
- **Some valid entries cause a warning.** `cao profile validate` warns that
  `fs_write`, `discovery`, `*`, `@cao-ops-mcp-server` and `@<server>` are "not in
  CAO's recognized vocabulary". That is a warning, not an error.
- **You can't limit access to certain paths.** `fs_write` covers every file the
  agent can reach. "Only write to `docs/`" in the instructions is a request.

### Is the list enforced?

It depends on the provider:

| Enforcement | Providers |
|---|---|
| Enforced | `claude_code`, `kiro_cli`, `copilot_cli`, `opencode_cli`, `grok_cli` |
| The agent is only asked to comply | `codex`, `kimi_cli`, `qwen_cli`, `antigravity_cli`, `omp`, `mcode`, `vibe` |
| Set in a separate Hermes profile | `hermes` |
| Ignored | `cursor_cli` |

**CAO runs Claude Code with `--dangerously-skip-permissions` by default**, so it
doesn't ask before using a tool. `allowedTools` is then the main limit on what
the agent can do. Set `permissionMode` if you want Claude Code's own permission
checks as well.

## Roles

`role` is a shortcut for a set of tools. If you set neither `role` nor
`allowedTools`, the agent gets the `developer` tools.

| Role | Tools | Use it for |
|---|---|---|
| `developer` | `@builtin`, `fs_*`, `execute_bash`, `web_fetch`, `@cao-mcp-server` | Writing and running code |
| `reviewer` | `@builtin`, `fs_read`, `fs_list`, `@cao-mcp-server` | Read-only work. It can't run commands, including `git diff` |
| `supervisor` | `@cao-mcp-server`, `fs_read`, `fs_list` | Delegating to other agents |
| `workflow_scout` | `@builtin`, `fs_read`, `execute_bash`, `@cao-mcp-server` | Finding existing CAO workflows |

Any other role must be defined in CAO's global `settings.json`; otherwise the
install fails. Use `allowedTools` instead to keep the profile self-contained.

## All parameters

Most profiles need only the first table.

### Main

| Parameter | Type | Description |
|---|---|---|
| `name` | text | Profile name. `cao-crew` replaces it on every run, but `cao profile validate` requires it |
| `description` | text | Short summary, shown in `cao profile list` |
| `provider` | text | Agent CLI to run: `claude_code`, `codex`, `kiro_cli`, `copilot_cli`, `opencode_cli`, `cursor_cli`, `antigravity_cli`, `grok_cli`, `kimi_cli`, `qwen_cli`, `hermes`, `omp`, `mcode` or `vibe`. Missing or misspelled values mean `kiro_cli`, but `cao-crew` stops on a misspelled one |
| `model` | text | Model to use, as the provider's CLI names it. Defaults to the CLI's own choice. Not every provider uses it |
| `role` | text | Preset set of tools. See [Roles](#roles) |
| `allowedTools` | list | Exact set of tools. Overrides `role`. See [Tools](#tools-allowedtools) |
| `mcpServers` | map | MCP servers for the agent. Each has a `command` (with optional `args`, `env` and `timeout`) or a `url` (with optional `type` and `headers`). **A `command` runs on your machine** |

### Delegation and prompts

| Parameter | Type | Description |
|---|---|---|
| `delegateTools` | list | The most this agent may allow the workers it creates, using the same names as `allowedTools`. Defaults to `*` for `supervisor` and to the agent's own tools otherwise |
| `skills` | list | CAO skills to tell the agent about, by name or pattern such as `ads-*`. Leave out for all, or use `[]` for none |
| `prompt` | text | Extra prompt text. How it is used depends on the provider: Kiro puts it in the agent file, while Copilot, OpenCode and OMP use it only if the file has no instructions. Prefer writing instructions below the frontmatter |

### Search

Used by `cao profile find`.

| Parameter | Type | Description |
|---|---|---|
| `tags` | list | Keywords. Up to 32, each up to 64 letters, digits, `_` or `-` |
| `capabilities` | list | Short statements of what the agent can do. Up to 32, each up to 128 characters |

### Startup, containers and workflows

| Parameter | Type | Description |
|---|---|---|
| `provider_init_timeout` | number | Seconds to wait for the agent CLI to start |
| `container` | map | For an agent CLI that runs in a container. `path_maps` lists `host` and `guest` path pairs. It doesn't create the container |
| `params` | map | Inputs that a CAO workflow step must supply when it uses this profile. Each can have `type`, `required`, `default`, `description` and `enum`. Don't put secrets here |

### Claude Code only

| Parameter | Type | Description |
|---|---|---|
| `permissionMode` | text | Claude Code permission mode: `default`, `acceptEdits`, `plan`, `auto` or `bypassPermissions`. Replaces `--dangerously-skip-permissions` |
| `claudeConfig` | map | `effort` (`low`, `medium`, `high` or `xhigh`) and `fallback_model` |
| `native_agent` | text | Use an agent from `~/.claude/agents/`. Claude Code then takes its setup from that agent instead of this profile |

### Kiro only

| Parameter | Type | Description |
|---|---|---|
| `engine` | text | Kiro engine: `v2` (default) or `v3`. `kas` means `v3` |
| `kiroConfig` | map | `effort` level |
| `tools` | list | Kiro's own tool names. Overrides the list CAO builds from `allowedTools`. Kimi also reads this parameter, with its own tool names |
| `toolAliases` | map | Alternative names for tools |
| `toolsSettings` | map | Settings for individual tools |
| `resources` | list | Extra files for the agent's context |
| `hooks` | map | Kiro hooks. **These run commands on your machine** |
| `useLegacyMcpJson` | true/false | Also load MCP servers from Kiro's own config. Default `false` |

### Other providers

| Parameter | Provider | Type | Description |
|---|---|---|---|
| `codexProfile` | Codex | text | Named Codex config file, `~/.codex/<name>.config.toml` |
| `codexConfig` | Codex | map | Codex config overrides, such as `model_reasoning_effort: high` |
| `hermesProfile` | Hermes | text | Command for a specific Hermes profile |
| `grokNativeWorkflows` | Grok | true/false | Allow Grok's own subagents and workflows. Default `false` |
| `kimiSwarm` | Kimi | true/false | Turn Kimi's own swarm of subagents on or off |
| `kimiSwarmMaxConcurrency` | Kimi | number | Subagents to run at once, 1 to 10 |

CAO also writes a parameter called `x-cao-source-stem` into its own copies.
Don't set it yourself.
