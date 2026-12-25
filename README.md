# riffer-lyre

A personal chat agent in Ruby, built on [riffer](https://github.com/janeapp/riffer) and [riffer-rig](https://github.com/bottrall/riffer-rig).

The design is still being worked out. So far you can check a profile's settings, but not chat with it.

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

## Development

You need the Ruby in `.ruby-version`. Then, on a fresh checkout:

```sh
bin/setup
bin/check
```

[`AGENTS.md`](AGENTS.md) holds the other commands and the conventions, for people and agents alike. The setup is adapted from riffer-rig, which is MIT licensed, copyright Jake Bottrall.

## License

[MIT](LICENSE)
