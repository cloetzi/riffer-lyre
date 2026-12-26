# riffer-lyre

A personal chat agent in Ruby, built on [riffer](https://github.com/janeapp/riffer) and [riffer-rig](https://github.com/bottrall/riffer-rig).

The design is still being worked out. So far you can check a profile's settings, see where they come from and ask the profile one question, but not hold a conversation.

## Check a profile

A profile is a folder with its settings in `.riffer/settings.json`. Settings that several profiles share go in `_shared/settings.json` next to the profile folders.

```sh
lyre check profiles/example
```

From a checkout of this repository, run `exe/lyre`. The command needs no network and no secrets, so it can run in CI on every pull request to the repository that holds your profiles.

| Exit status | Meaning                                                                                                              |
| ----------- | -------------------------------------------------------------------------------------------------------------------- |
| 0           | The profile is valid. An environment variable that a header uses but that is unset gets a note on the standard output |
| 1           | The profile has problems, one per line on the error output                                                           |
| 2           | The command was used wrongly, or the folder does not exist                                                           |

## See where a setting comes from

```sh
lyre config profiles/example
```

This prints one line per setting, sorted by name, with its value and the file it came from. The last line is a fingerprint, which changes when a setting does:

```
mcp.servers.calendar.auth.key               ["CALENDAR_KEY"]                example/.riffer/settings.json  CALENDAR_KEY is set
mcp.servers.calendar.headers.Authorization  "Bearer ${key}"                 example/.riffer/settings.json
mcp.servers.calendar.url                    "https://calendar.example/mcp"  example/.riffer/settings.json
model                                       "anthropic/claude-sonnet-4-5"   example/.riffer/settings.json
reasoning                                   "high"                          _shared/settings.json
fingerprint                                 b137a56b923384e3ba765362ec6a9be57533235315ddd8eab4aec423464279ea
```

Header values print as written in the file. `lyre check` refuses a value written into a header or URL parameter whose name suggests a secret, such as `Authorization` or `password`, but it can't tell a secret in the path of a URL from a normal path, so never write one there. For each `auth` entry the line names the variable Lyre would use, or says that no variable is set, but never prints a variable's value. A profile with problems gets the same messages and exit status as with `lyre check`, and unset variables don't stop the command.

## Ask a question

```sh
lyre ask profiles/example "What is on my calendar tomorrow?"
```

This connects to the profile's MCP servers, asks the model, prints the answer as it arrives and exits. Nothing is saved. The answer goes to the standard output. Everything else goes to the error output: the settings' fingerprint, a line for each MCP server that could not be reached, a line for each MCP tool that can't be used, and problems. The answer then does without those tools.

Lyre refuses a profile it could write to, because it could then change its own settings. Mount the profile and `_shared` read-only, or pass `--dev` to skip this check while you work on a profile:

```sh
lyre ask --dev profiles/example "What is on my calendar tomorrow?"
```

Every environment variable that the settings need must be set, and so must the key of the model's provider, such as `ANTHROPIC_API_KEY`. A tool listed under `ask` is never called, because there is no way to approve it yet. Ctrl-C cancels the question.

A turn stops after 50 steps, where a step is one request to the model, and `lyre ask` then says that the answer is not complete. Set `max_steps` in the settings to change the limit.

| Exit status | Meaning                                                                                              |
| ----------- | ---------------------------------------------------------------------------------------------------- |
| 0           | The model answered                                                                                   |
| 1           | The profile has a problem, Lyre could write to it, the model failed, or the answer stopped too early |
| 2           | The command was used wrongly, or the folder does not exist                                           |
| 130         | Ctrl-C cancelled the question                                                                        |

## Development

You need the Ruby in `.ruby-version`. Then, on a fresh checkout:

```sh
bin/setup
bin/check
```

[`AGENTS.md`](AGENTS.md) holds the other commands and the conventions, for people and agents alike. The setup is adapted from riffer-rig, which is MIT licensed, copyright Jake Bottrall.

## License

[MIT](LICENSE)
