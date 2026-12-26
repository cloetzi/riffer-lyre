# riffer-lyre

A personal chat agent in Ruby, built on [riffer](https://github.com/janeapp/riffer) and [riffer-rig](https://github.com/bottrall/riffer-rig).

The design is still being worked out. So far you can check a profile, see where its settings come from, ask the profile one question and chat with it in the terminal, but not yet in a chat app.

## The profile folder

A profile is a folder that holds everything one agent is set up with. [`profiles/example`](profiles/example) is a complete one to copy:

```
profiles/
  _shared/settings.json            settings that every profile beside it starts from
  example/
    AGENTS.md                      who the agent is and how it should behave
    .riffer/settings.json          this profile's settings
    skills/weekly-plan/SKILL.md    instructions the agent loads when a task calls for them
```

`.riffer/settings.json` and `AGENTS.md` are required. A profile that needs no `AGENTS.md` says so with `"extensions": {"disabled": ["persona"]}`; `skills` and `mcp` can be disabled the same way. A setting in the profile wins over the same one in `_shared`, and an MCP server or a provider that both name is taken whole from the profile.

Each entry under `mcp.servers` is a server whose tools the agent may use. The agent only sees the tools that match a pattern under `tools.allow` or `tools.ask`. Settings never hold a secret: `auth` names the environment variable to read it from, and a `${name}` placeholder in `headers`, in the path of `url` or in the value of one of its parameters says where it goes:

```json
"url": "https://notes.example/mcp?api_key=${key}",
"auth": { "key": ["NOTES_KEY"] }
```

A variable can also come from a file, as Compose and Kubernetes provide secrets: set `NOTES_KEY_FILE` to the path of a file that holds the value of `NOTES_KEY`. This works for every variable that `auth` or a provider's `key` names, and for the keys of the providers that Lyre knows, such as `ANTHROPIC_API_KEY_FILE`. A line break at the end of the file is removed. Lyre refuses to start when both variables are set, or when the file is missing or empty.

A secret in a URL is percent-encoded. A placeholder anywhere else in a URL is refused, so the environment can't decide where data goes. When a server fails, Lyre puts `[secret]` in place of these values in the message it prints and gives the model. The servers in the example don't exist, so replace their URLs with your own.

### Use a local model or a gateway

A model that runs on your own machine, or behind a gateway, needs an entry under `providers` that says where it is. The endpoint must speak OpenAI's Chat Completions API, as llama.cpp, Ollama, vLLM and most gateways do:

```json
{
  "model": "local/qwen3:4b",
  "providers": {
    "local": {
      "url": "http://models.internal:8080/v1",
      "insecure_http": true,
      "key": ["LOCAL_MODEL_KEY"]
    }
  }
}
```

The part of `model` before the first `/` is the name of the provider, which you choose, and the rest is the model's name at that endpoint. A name uses only letters, digits, `-` and `_`, and can't be one that Lyre already knows, such as `anthropic` or `openai`.

| Setting         | Meaning                                                                                                                                  |
| --------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `url`           | The address that `/chat/completions` is added to, usually ending in `/v1`                                                                |
| `insecure_http` | Must be `true` for an `http://` address, because the conversation and the key are then sent unencrypted                                  |
| `key`           | Optional. The environment variables that can hold the key; the first one that is set is used. Lyre refuses to start when none of them is |
| `options`       | Optional. Fields that Lyre adds to every request to this endpoint, for what only this endpoint or model understands                      |

`reasoning` is sent as `reasoning_effort`, and `off` as `none`. Leave it out if the endpoint refuses it. An endpoint can also ignore it: llama.cpp lets Qwen3 think even with `off`. This entry in the provider turns its thinking off:

```json
"options": { "chat_template_kwargs": { "enable_thinking": false } }
```

An option replaces a field of the same name that Lyre sends, such as `reasoning_effort`. `model`, `messages`, `tools`, `stream` and `stream_options` are refused. Options are not secret: `lyre config` prints them.

Conversations only go where the settings say. Lyre refuses to start when a variable such as `OPENAI_BASE_URL` or `OPENAI_CUSTOM_HEADERS` is set.

`episodes` says when a long chat starts afresh behind the scenes, so that the model never gets all of it: after `idle_hours` of quiet (4 unless set), or when it no longer fits the model. The model then sees the last `carry_messages` messages (6 unless set) of what was said before. Every message stays saved. `lyre ask` doesn't use this setting, because it saves nothing.

```json
"episodes": { "idle_hours": 4, "carry_messages": 6 }
```

Five commands work on a profile. From a checkout of this repository, run them as `exe/lyre`:

| Command       | What it does                                            |
| ------------- | ------------------------------------------------------- |
| `lyre check`  | Says whether Lyre can start with the profile            |
| `lyre config` | Shows every setting and the file it comes from          |
| `lyre ask`    | Asks the profile one question and prints the answer     |
| `lyre chat`   | Holds a conversation in the terminal and remembers it   |
| `lyre serve`  | Connects chat apps to conversations, as a daemon        |

## Check a profile

```sh
lyre check profiles/example
```

The command needs no network and no secrets, so it can run in CI on every pull request to the repository that holds your profiles. `lyre ask`, `lyre chat` and `lyre serve` run the same checks before they start:

| Part                | What must hold                                                                                                                                                 |
| ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Both settings files | Each is a JSON object with known keys, valid values and no secrets, and the model's provider and disabled extensions exist                                     |
| `AGENTS.md`         | It is a readable UTF-8 file, unless the `persona` extension is disabled                                                                                        |
| `skills`            | Every `SKILL.md` is readable, has front matter with a valid name and description, and is in a folder with that name, unless the `skills` extension is disabled |

`AGENTS.md` and the skills are checked once the settings have no problems, because the settings can disable them.

| Exit status | Meaning                                                                                                                                                                                                                                   |
| ----------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0           | The profile is valid. A note on the standard output names each environment variable that a header, a URL or a provider's `key` uses but that is unset, and each `auth` entry that would let an MCP server get the key of a model provider, such as `ANTHROPIC_API_KEY`, and each channel on which nobody is allowed to write |
| 1           | The profile has problems, one per line on the error output                                                                                                                                                                                |
| 2           | The command was used wrongly, or the folder does not exist                                                                                                                                                                                |

## See where a setting comes from

```sh
lyre config profiles/example
```

This prints one line per setting, sorted by name, with its value and the file it came from. The last line is a fingerprint of the merged settings, `AGENTS.md`, and the name, front matter and text of each skill. It changes when any of them does, but not with the order of the settings or the value of a secret:

```
mcp.servers.calendar.auth.key               ["CALENDAR_KEY"]                    example/.riffer/settings.json  CALENDAR_KEY is set
mcp.servers.calendar.headers.Authorization  "Bearer ${key}"                     example/.riffer/settings.json
mcp.servers.calendar.timeout                30                                  example/.riffer/settings.json
mcp.servers.calendar.tools.allow            ["list_*"]                          example/.riffer/settings.json
mcp.servers.calendar.tools.ask              ["create_*","delete_*"]             example/.riffer/settings.json
mcp.servers.calendar.url                    "https://calendar.example.org/mcp"  example/.riffer/settings.json
mcp.servers.notes.tools.allow               ["search_*","read_*"]               _shared/settings.json
mcp.servers.notes.url                       "https://notes.example.org/mcp"     _shared/settings.json
model                                       "anthropic/claude-sonnet-5-6"       example/.riffer/settings.json
reasoning                                   "medium"                            _shared/settings.json
fingerprint                                 a6ec440108a1d52f39fd111fdec12796b5cd656f93ecf87f54deb040c89ce2d4
```

Header values and URLs print as written in the file. `lyre check` refuses a value written into a header or URL parameter whose name suggests a secret, such as `Authorization` or `password`, but it can't tell a secret in the path of a URL from a normal path, so never write one there: use a placeholder. For each `auth` entry and each provider's `key` the line names the variable Lyre would use, or says that no variable is set, but never prints a variable's value. A profile with problems gets the same messages and exit status as with `lyre check`, and unset variables don't stop the command.

## Ask a question

```sh
lyre ask profiles/example "What is on my calendar tomorrow?"
```

This connects to the profile's MCP servers, asks the model, prints the answer as it arrives and exits. The settings, `AGENTS.md` and the skills are read once at the start, so an edit to the profile takes effect the next time Lyre starts. Nothing is saved. The answer goes to the standard output. Everything else goes to the error output: the profile's fingerprint, a line for each MCP server that could not be reached, a line for each MCP tool that can't be used, and problems. The answer then does without those tools.

Lyre refuses a profile it could write to, because it could then change its own settings. Mount the profile and `_shared` read-only, or pass `--dev` to skip this check while you work on a profile:

```sh
lyre ask --dev profiles/example "What is on my calendar tomorrow?"
```

Every environment variable that the settings need must be set, itself or [through a file](#the-profile-folder), and so must the key of a model provider that Lyre already knows, such as `ANTHROPIC_API_KEY`. A tool listed under `ask` is never called, because there is no way to approve it yet. Ctrl-C cancels the question.

A turn stops after 50 steps, where a step is one request to the model, and `lyre ask` then says that the answer is not complete. Set `max_steps` in the settings to change the limit.

| Exit status | Meaning                                                                                              |
| ----------- | ---------------------------------------------------------------------------------------------------- |
| 0           | The model answered                                                                                   |
| 1           | The profile has a problem, Lyre could write to it, the model failed, or the answer stopped too early |
| 2           | The command was used wrongly, or the folder does not exist                                           |
| 130         | Ctrl-C cancelled the question                                                                        |

## Chat in the terminal

```sh
lyre chat --state ~/lyre-state profiles/example
```

Each line you type is a message. The answers go to the standard output as they arrive, and everything else goes to the error output. A message typed during an answer waits for its turn.

| You do                        | What happens                                                                         |
| ----------------------------- | ------------------------------------------------------------------------------------ |
| Send `stop`, or press Ctrl-C  | The running answer stops, and the messages that wait are dropped                     |
| Send `retry` after a failure  | The failed message is sent again                                                     |
| Press Ctrl-C again            | Lyre leaves, also when the model has not reacted to the first one yet                |
| End the input, such as Ctrl-D | Lyre answers the messages it has and leaves, so `echo "Hello" \| lyre chat` works too |

The conversation is saved in the state folder, and `lyre chat` continues it the next time. Lyre creates the folder. It must be outside the profile, only your user may be able to open it, and only one Lyre can use it at a time. To start afresh, name another folder.

The profile and the environment work as with `lyre ask`, and so does `--dev`. A failed answer doesn't end the chat.

| Exit status | Meaning                                                                                     |
| ----------- | ------------------------------------------------------------------------------------------- |
| 0           | You left the chat                                                                           |
| 1           | The profile or the state folder has a problem, or Lyre could write to the profile           |
| 2           | The command was used wrongly, or the profile folder does not exist                          |
| 130         | Ctrl-C ended Lyre before the chat started, or while it was leaving                          |

## Run as a daemon

```sh
lyre serve --state /state profiles/example
```

This is the long-running process that connects chat channels to conversations. **No channel is built in yet**, so for now the command refuses every profile. [Matrix](https://github.com/cloetzi/riffer-lyre/issues/69) will be the first.

`channels` in the settings names each channel and who may write there. Lyre ignores everyone else, and an empty or missing list allows nobody:

```json
"channels": { "matrix": { "allowed": ["@owner:example.org"] } }
```

Each room is a conversation of its own, saved in the state folder and continued after a restart. Rooms are answered at the same time, the messages of one room in turn. In a room, "stop" ends the running answer and "retry" repeats a message whose answer failed.

Lyre doesn't start with a problem in the profile, a profile it could write to (unless you pass `--dev`), a channel that can't connect, or a state folder that another Lyre uses. It opens no port.

On TERM or Ctrl-C it takes no more messages and gives running answers 20 seconds to finish. It drops the messages that were still waiting and says so in the room. Give it 35 seconds before you kill it: Docker waits only 10 by default.

After each turn, one line of JSON goes to the standard output. It never holds the text of a message, a tool's arguments, a sender or a secret:

```json
{"profile":"example","fingerprint":"a6ec…","channel":"matrix","steps":2,"tools":["calendar__list_events"],"tokens":{"input_tokens":5120,"output_tokens":96},"seconds":3.4,"stop_reason":"completed"}
```

`tokens` is `null` when the provider doesn't report them. `stop_reason` is `failed` when the turn ended in an error. Everything else goes to the error output.

| Exit status | Meaning                                                    |
| ----------- | ---------------------------------------------------------- |
| 0           | Lyre was told to stop and closed                           |
| 1           | Lyre could not start, for the reasons on the error output  |
| 2           | The command was used wrongly, or the folder does not exist |
| 130         | Ctrl-C ended Lyre before it had started                    |

## Run in a container

[`compose.yaml`](compose.yaml) is an example that runs `lyre serve` locked down. Lyre is a normal user there, without any capabilities, and can write only to the state volume and a small `/tmp`. The profiles are mounted read-only, no port is open, and memory and processes are limited. There is no published image yet, so Compose builds it from this checkout. The state is in a volume, which `docker compose down` keeps and `docker compose down --volumes` deletes.

1. Put your profile in `profiles/`, next to `_shared`, and its name in `command` in `compose.yaml`.
2. Write each key that the profile needs into a file of its own:

   ```sh
   mkdir -m 700 secrets
   printf %s "$ANTHROPIC_API_KEY" > secrets/anthropic_api_key
   chmod 644 secrets/*
   ```

   Compose mounts these files with the permissions they have here, and Lyre runs as user 10001, so the files must be readable by everyone. The folder keeps the other users of your machine out.
3. In `compose.yaml`, list each file under `secrets`, name it in the service's `secrets`, and set the variable that ends in `_FILE`. The example does this for the keys that `profiles/example` needs.
4. Check the profile, then start Lyre:

   ```sh
   docker compose run --rm lyre check /profiles/example
   docker compose up --detach
   ```

`lyre serve` refuses every profile until a channel exists, so for now try the container with a conversation in the terminal. It uses the same state volume:

```sh
docker compose run --rm lyre chat --state /state /profiles/example
```

## Development

You need the Ruby in `.ruby-version`. Then, on a fresh checkout:

```sh
bin/setup
bin/check
```

[`AGENTS.md`](AGENTS.md) holds the other commands and the conventions, for people and agents alike. The setup is adapted from riffer-rig, which is MIT licensed, copyright Jake Bottrall.

## License

[MIT](LICENSE)
