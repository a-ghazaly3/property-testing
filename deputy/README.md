# deputy

The command-line tool that hands property-test work on a Dart package to an AI
agent. The agent proposes tests, and deputy checks them with sheriff before
anything counts.

deputy is built for people and for agents: every command takes `--json`, every
error has a stable code and a hint, and nothing prompts without a terminal.

## Install

deputy is installed globally, never added to an app (D29):

```sh
dart pub global activate --source git https://github.com/a-ghazaly3/property-testing.git --git-path deputy
```

Add `--git-ref <tag>` to pin a version. Make sure `~/.pub-cache/bin` is on
`PATH`.

## Commands

| Command | Status | What it does |
|---|---|---|
| `deputy init [--agent claude\|print\|custom] [--ref <ref>] [--skills]` | works, except `--skills` | Writes `deputy.yaml`, and adds sheriff as a git dev-dependency |
| `deputy doctor` | not implemented yet | Checks the SDKs, sheriff, git, the agent CLI and the skills |
| `deputy scan <file\|dir>...` | not implemented yet | Suggests a property pattern and verdict for each declaration |
| `deputy brief <file>` | not implemented yet | Prints the brief, for an agent already in a session |
| `deputy generate <file>... [--agent <name>] [--rounds <n>]` | not implemented yet | Briefs an agent, then verifies its tests |
| `deputy verify [<test file>...] [--agent <name>] [--rounds <n>] [--no-triage]` | not implemented yet | Formats, analyzes and runs the property tests, and reports |
| `deputy approve <id>` | not implemented yet; refuses without a terminal | A person approves a change to a failed property |
| `deputy prove <test file>...` | not yet available (stretch) | Proves the laws in a test file with Lean |

`deputy <command> --help` shows each command's options and an example.

### `deputy init`

Run it from the package root:

```sh
deputy init                 # deputy.yaml with agent: claude, sheriff at ref main
deputy init --agent print --ref main --json
```

- It runs `dart pub add 'dev:sheriff@{"git":{"url":"https://github.com/a-ghazaly3/property-testing.git","path":"sheriff","ref":"main"}}'`.
  A Flutter package, one whose pubspec depends on the `flutter` SDK, gets
  `flutter pub add` instead.
- `--ref` defaults to `main` until the v0.1.0 tag exists.
- Running it again changes nothing that's already set up, and says so. It never
  changes an existing `deputy.yaml` or an existing sheriff dependency. When
  `--agent` or `--ref` asks for something else, it fails with
  `init.agent_differs` or `init.sheriff_differs` and gives the command that
  makes the change.
- It checks everything before changing anything, and it adds sheriff before
  writing `deputy.yaml`, so a failure leaves the package as it was.

## Output

Without `--json`, results go to stdout, and logs and errors go to stderr. An
error prints as two lines:

```
error[config.unknown_key]: deputy.yaml line 2: unknown key `round`.
hint: Did you mean `rounds`? Write `rounds: 3`.
```

With `--json`, stdout gets exactly one JSON document, whatever happens, and
logs go to stderr. Each document starts with its schema id:

| Schema id | When | JSON Schema |
|---|---|---|
| `deputy.<command>/1` | the command ran to the end | `doc/schema/<command>-1.schema.json` (only `init` so far) |
| `deputy.error/1` | the command failed | [`doc/schema/error-1.schema.json`](doc/schema/error-1.schema.json) |
| `deputy.help/1` | `--help` was given | [`doc/schema/help-1.schema.json`](doc/schema/help-1.schema.json) |

```json
{"schema":"deputy.error/1","command":"init","error":{"code":"config.unknown_key","message":"deputy.yaml line 2: unknown key `round`.","hint":"Did you mean `rounds`? Write `rounds: 3`."}}
```

`test/recorded/` holds a recorded output for each schema.

deputy never prompts, prints colour or animates progress when stdout isn't a
terminal, when `NO_COLOR` is set, or with `--json`. A step that would need to
ask a person fails with `needs.terminal` instead.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | everything ran and passed |
| 1 | a property failed (a bug was reported) |
| 2 | the agent didn't produce compiling tests within `rounds` |
| 3 | a guard or property-lock violation |
| 4 | a blocking problem in the setup: no package, a missing SDK, or a tool deputy ran failed |
| 64 | a usage error: fix the command line or `deputy.yaml` |
| 70 | a bug in deputy |

## Error codes

Codes are stable: agents match on them, and they are never renamed.

| Code | Exit | When |
|---|---|---|
| `usage.invalid` | 64 | The command line was rejected: an unknown command or option, a value that isn't allowed, or arguments to a command that takes none. |
| `command.not_implemented` | 64 | The command, or one of its flags, isn't built yet. |
| `needs.terminal` | 64 | A step needs to ask a person, and there's no interactive terminal (or `NO_COLOR` or `--json` was given). |
| `config.invalid_yaml` | 64 | `deputy.yaml` isn't valid YAML. |
| `config.unknown_key` | 64 | `deputy.yaml` has a key deputy doesn't know. The hint suggests the closest key. |
| `config.wrong_type` | 64 | A `deputy.yaml` value has the wrong type, e.g. `rounds: "3"`. |
| `config.invalid_value` | 64 | A `deputy.yaml` value isn't allowed, e.g. `agent: gpt` or `tests` outside `test/`. |
| `init.agent_differs` | 64 | `init --agent` asks for a different agent than `deputy.yaml` sets. |
| `init.sheriff_differs` | 64 | `init --ref` asks for a different sheriff than the package depends on. |
| `package.not_found` | 4 | There's no `pubspec.yaml` in the working directory. |
| `package.invalid_pubspec` | 4 | `pubspec.yaml` can't be read as a package's pubspec. |
| `tool.not_found` | 4 | A tool deputy runs, `dart` or `flutter`, isn't on `PATH`. |
| `tool.failed` | 4 | A tool deputy ran failed. The message shows what it printed. |
| `internal.error` | 70 | A bug in deputy. |

## `deputy.yaml`

Every key is optional. `deputy init` writes the defaults:

```yaml
agent: claude          # claude | print | custom
command: null          # custom only, e.g. "my-agent --prompt-file {brief}"
rounds: 3              # times compile errors go back to the agent
tests: test/sheriff    # where generated tests go, under test/
claude:
  model: null          # null means Claude Code's default model
  max_budget_usd: 5    # passed to claude --max-budget-usd
```

An unknown key or a wrong type fails with a coded error that names the key,
its line, and the fix.

## Development

```sh
dart test                    # from deputy/
DEPUTY_RECORD=1 dart test test/schema_test.dart   # rewrite test/recorded/ after an intended change
```
