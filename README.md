# riffer-lyre

A personal chat agent in Ruby, built on [riffer](https://github.com/janeapp/riffer) and [riffer-rig](https://github.com/bottrall/riffer-rig).

The design is still being worked out. So far you can check a profile's settings and see where they come from, but not chat with it.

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

Header values print as written in the file. For each `auth` entry the line names the variable Lyre would use, or says that no variable is set, but never prints a variable's value. A profile with problems gets the same messages and exit status as with `lyre check`, and unset variables don't stop the command.

## Development

You need the Ruby in `.ruby-version`. Then, on a fresh checkout:

```sh
bin/setup
bin/check
```

[`AGENTS.md`](AGENTS.md) holds the other commands and the conventions, for people and agents alike. The setup is adapted from riffer-rig, which is MIT licensed, copyright Jake Bottrall.

## License

[MIT](LICENSE)
