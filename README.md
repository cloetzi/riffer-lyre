# riffer-lyre

A personal chat agent in Ruby, built on [riffer](https://github.com/janeapp/riffer) and [riffer-rig](https://github.com/bottrall/riffer-rig).

The design is still being worked out. So far you can check a profile, see where its settings come from, ask the profile one question, and chat with it in the terminal or in Matrix.

## From an empty folder to a first chat

You need Docker with Compose, and a model behind an endpoint that speaks OpenAI's Chat Completions API and can call tools, on your own machine or elsewhere. For a model from Anthropic, leave `providers` out of the settings below and give Lyre its key as in [Run in a container](#run-in-a-container).

1. Get Lyre and make the folders:

   ```sh
   git clone https://github.com/cloetzi/riffer-lyre
   cp riffer-lyre/compose.yaml .
   mkdir -p profiles/home/.riffer
   mkdir -m 700 secrets
   openssl rand -hex 32 > secrets/matrix_key
   chmod 644 secrets/matrix_key
   ```

2. Say who the agent is in `profiles/home/AGENTS.md`:

   ```markdown
   You are my personal assistant. Answer briefly, and lead with the answer.
   ```

3. Say which model it uses in `profiles/home/.riffer/settings.json`. Replace the address and the model's name with yours. Lyre runs in a container, where `localhost` is the container itself, so use the address that your machine has in the network:

   ```json
   {
     "model": "local/qwen3:4b",
     "providers": {
       "local": { "url": "http://192.168.1.10:8080/v1", "insecure_http": true }
     }
   }
   ```

4. In `compose.yaml`, change these parts and leave the others as they are:

   ```yaml
   services:
     lyre:
       build: ./riffer-lyre
       command: ["serve", "--state", "/state", "/profiles/home"]
       environment:
         LYRE_MATRIX_KEY_FILE: /run/secrets/matrix_key
         TZ: Europe/Berlin
       secrets: [matrix_key]

     sandbox:
       build:
         context: ./riffer-lyre
         target: sandbox

   secrets:
     matrix_key:
       file: ./secrets/matrix_key
   ```

   `TZ` is your time zone. Without it Lyre takes the time for UTC, so "tomorrow" can be the wrong day.

   `sandbox` runs Ruby for the model, once your settings name it, as [The sandbox](#the-sandbox) explains. Without gVisor, remove its line `runtime: runsc`, or Docker can't start it.

5. Check the profile and chat in the terminal. The first command also builds the image, which takes about ten minutes:

   ```sh
   docker compose run --rm lyre check /profiles/home
   docker compose run --rm lyre chat --state /state /profiles/home
   ```

6. To chat in Matrix, make an account for Lyre on your homeserver and add it to the settings, next to `model`, with your own account under `allowed`:

   ```json
   "channels": {
     "matrix": {
       "homeserver": "https://matrix.example.org",
       "user": "@lyre:example.org",
       "allowed": ["@owner:example.org"],
       "store_key": ["LYRE_MATRIX_KEY"]
     }
   }
   ```

7. Sign in once, as [Sign in once](#sign-in-once) explains, and start Lyre:

   ```sh
   docker compose run --rm lyre login --state /state /profiles/home
   docker compose up --detach
   ```

   Then write to Lyre in the encrypted chat that you started during the sign-in.

Next, give the agent tools and skills: [the profile folder](#the-profile-folder) explains how. You can keep `compose.yaml` and `profiles/` in a git repository of your own, but never `secrets/`. An edit takes effect after `docker compose restart`.

## The profile folder

A profile is a folder that holds everything one agent is set up with. [`profiles/example`](profiles/example) is a complete one to copy:

```
profiles/
  _shared/settings.json            settings that every profile beside it starts from
  example/
    AGENTS.md                      who the agent is and how it should behave
    .riffer/settings.json          this profile's settings
    schedule.yml                   what the agent does at set times (optional)
    skills/weekly-plan/SKILL.md    instructions the agent loads when a task calls for them
```

`.riffer/settings.json` and `AGENTS.md` are required. A profile that needs no `AGENTS.md` says so with `"extensions": {"disabled": ["persona"]}`; `skills`, `learned_skills`, `mcp`, `memory`, `note`, `reminders`, `recall`, `ruby_eval`, `send_file` and `forget` can be disabled the same way. A setting in the profile wins over the same one in `_shared`, and an MCP server or a provider that both name is taken whole from the profile.

Each entry under `mcp.servers` is a server whose tools the agent may use. The agent only sees the tools that match a pattern under `tools.allow` or `tools.ask`. Settings never hold a secret: `auth` names the environment variable to read it from, and a `${name}` placeholder in `headers`, in the path of `url` or in the value of one of its parameters says where it goes:

```json
"url": "https://notes.example/mcp?api_key=${key}",
"auth": { "key": ["NOTES_KEY"] }
```

A variable can also come from a file, as Compose and Kubernetes provide secrets: set `NOTES_KEY_FILE` to the path of a file that holds the value of `NOTES_KEY`. This works for every variable that `auth`, `client_secret`, a provider's `key`, a channel's `store_key` or `backup.key` names, and for the keys of the providers that Lyre knows, such as `ANTHROPIC_API_KEY_FILE`. A line break at the end of the file is removed. Lyre refuses to start when both variables are set, or when the file is missing or empty.

A secret in a URL is percent-encoded. A placeholder anywhere else in a URL is refused, so the environment can't decide where data goes. When a server fails, Lyre puts `[secret]` in place of these values in the message it prints and gives the model. The servers in the example don't exist, so replace their URLs with your own.

A server's `max_result` is the most characters of one tool result that the model gets: 16,000 unless you set it, which is about 4,000 tokens of English text. Lyre cuts a longer result and tells the model how to ask for the rest. Every result stays in the conversation, so three full ones take about 12,000 tokens of the model's context until a new episode starts. Set a lower number for a model with a small context, and a higher one for a server whose results are only useful whole:

```json
"notes": {
  "url": "https://notes.example/mcp",
  "tools": { "allow": ["read_*"] },
  "max_result": 40000
}
```

A server that needs a sign-in has an `oauth` entry instead of a key. `{}` is enough when the server lets programs register themselves. Otherwise give the `client_id` that you registered, and name the variables that may hold its secret, if it has one:

```json
"calendar": {
  "url": "https://calendar.example/mcp",
  "oauth": { "client_id": "lyre", "client_secret": ["CALENDAR_CLIENT_SECRET"], "scopes": ["events.read"] },
  "tools": { "allow": ["list_*"] }
}
```

It needs an `https://` address, except on the same machine, and can't have an `Authorization` header as well. Lyre keeps the tokens in the state folder, in `runtime/mcp-tokens/`, and renews them by itself. While there is no valid one, it goes on without the tools of that server and says so once in the chat: `MCP server "calendar" needs a sign-in: run "lyre mcp login calendar"`. It uses a new sign-in within seconds, without a restart. When you change `url` or `client_id`, the old sign-in no longer counts. `lyre ask` has no state folder, so it can't use such a server.

#### Sign in to an MCP server

```sh
lyre mcp login calendar --state /state profiles/example
```

This works while `lyre serve` or `lyre chat` runs, but a Lyre must have used the state folder before. It needs no browser and no open port on the machine where Lyre runs:

1. Lyre shows where the server wants you to sign in, and the scopes that it asks for. Say "yes" only when you expect them, because the server chooses the address, and the scopes too unless the settings name them. With "no" nothing changes.
2. Open the address that it prints in a browser on any device, and sign in.
3. The browser then goes to `http://127.0.0.1:28467/callback` and shows an error page, because nothing answers there. Copy the whole address of that page, paste it into the terminal and press Enter. A terminal doesn't show what you paste. You have ten minutes for this.

Lyre asks for the `scopes` in the settings. Without them it asks for those that the server names. Set them to give Lyre less, or when Lyre still says that a sign-in is needed after you have signed in, because some servers need more than they name.

A server that doesn't let programs register themselves needs a client that you register by hand, in the settings of its sign-in server. Give it the redirect address `http://127.0.0.1:28467/callback`, exactly like this, and allow it the authorization code and refresh tokens. Then put its `client_id` into the settings, and name the variable with its secret in `client_secret` if it has one.

Without a name, `lyre mcp login --state /state profiles/example` lists the servers with an `oauth` entry and says for each whether Lyre has a sign-in. `lyre mcp logout calendar --state /state profiles/example` deletes the sign-in from the state folder. The server doesn't hear of it, so remove Lyre's access there too if somebody else may have the tokens.

| Exit status | Meaning                                                                                    |
| ----------- | ------------------------------------------------------------------------------------------ |
| 0           | Lyre is signed in or out, or the list is complete                                          |
| 1           | Nothing was changed, for the reason on the error output, such as a "no" or a wrong address |
| 2           | The command was used wrongly, or the profile folder does not exist                         |
| 130         | Ctrl-C ended it                                                                            |

### Have Lyre ask before it uses a tool

A tool that matches a pattern under `tools.ask` runs only after you allowed that one call, also when a pattern under `tools.allow` matches it too. Put every tool there that can do harm, because a web page or a mail that the model reads can talk it into a call:

```json
"tools": { "allow": ["list_*"], "ask": ["create_*", "delete_*"] }
```

Lyre writes the question itself, with the name of the tool and the values that it would get, so the model can't make it sound harmless:

```
Allow `create_event` on "calendar" with title: "Dentist", start: "2027-01-08 09:00"? Answer "yes" to allow it.
```

- Only a written "yes" that you send after the question counts, and it counts for one call. Lyre asks again for the next one, and when "retry" repeats a turn.
- Any other message means no, and the model reads it as a normal message before Lyre asks about another tool. "stop" ends the whole answer.
- A photo with the caption "yes" allows the call too, and the model then sees the photo.
- Without an answer Lyre waits for 30 minutes, and then says in the chat what it did not run. It asks nothing more in that turn unless you wrote something meanwhile. `"approvals": { "timeout": 600 }` in the settings changes the time, in seconds.
- When Lyre is closed while it waits, the tool has not run. After the restart it says that it was interrupted.
- After you allowed the same tool 5 times in a row, Lyre says once after its answer which change in the settings would stop the question. It never changes the settings itself. A "no" starts the count again, and so does a question without an answer. It says it again only after a "no" and 5 more. The counts are in the state folder, without the values that the tools got, and a backup has them.

While Lyre waits, the room is busy: jobs for it come after the answer, and Lyre does nothing in the background. A reminder with fixed words still arrives on time. It neither answers the question nor ends the wait. Jobs, quiet jobs and `lyre ask` can't ask you, so there the model gets the answer that the tool needs your approval and was not called.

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
| `options`       | Optional. Fields that Lyre adds to every chat request to this endpoint, for what only this endpoint or model understands                 |

`reasoning` is sent as `reasoning_effort`, and `off` as `none`. Leave it out if the endpoint refuses it. An endpoint can also ignore it: llama.cpp lets Qwen3 think even with `off`. This entry in the provider turns its thinking off:

```json
"options": { "chat_template_kwargs": { "enable_thinking": false } }
```

An option replaces a field of the same name that Lyre sends, such as `reasoning_effort`. `model`, `messages`, `tools`, `stream` and `stream_options` are refused. Options are not secret: `lyre config` prints them.

#### Which model to take

`bin/learn` runs twelve chats with a real model and checks what Lyre learns from them. It was run with one model at an OpenAI-compatible endpoint and two small ones under llama.cpp:

| Model | Size | Good at | Weak at |
| --- | --- | --- | --- |
| Mistral 5 Nano, at the endpoint's default reasoning | Not measured | All twelve chats, three times each | Tries page after page when the web tool finds nothing, and can put a step into a skill that the owner didn't ask for |
| gpt-oss 20B, `reasoning_effort` `low` | 12 GB, for a graphics card with 16 GB | Noting and correcting facts, finding old chats, forgetting | Asking for a check-in at the right time, setting a reminder rather than offering it, skills |
| Qwen3 4B Instruct 2507, Q4_K_M | 2.5 GB, the smallest one tried | Noting new facts, reminders, forgetting | Replacing a fact that changed, searching old chats, check-ins, skills |

Take Mistral 5 Nano or a stronger model if you can: what Lyre learns stays in every later chat, so a mistake there costs more than one in an answer. Of the two small ones, take the larger if it fits. This entry in the provider sets the reasoning of gpt-oss:

```json
"options": { "chat_template_kwargs": { "reasoning_effort": "low" } }
```

To check another model, run `bin/learn PROFILE` from a checkout, with the folder of a profile that uses it. It takes the model from the profile and nothing else, and the chats of the last run are in `tmp/learn`.

Conversations only go where the settings say. Lyre refuses to start when a variable such as `OPENAI_BASE_URL` or `OPENAI_CUSTOM_HEADERS` is set.

### Use another model for a job

`models` names a model for a job of its own. What a job leaves out is the same as in the chat, and a job never falls back to another model when its own is down:

```json
"models": { "review": { "model": "local/qwen3:30b", "reasoning": "high" } }
```

The jobs are `review`, which [looks back at a chat](#what-lyre-remembers) after it went quiet, and `speech`, which [turns speech into text](#turn-speech-into-text). Lyre checks their models and keys at the start.

### Let the model see photos

Lyre can't tell whether your model can look at photos, so say so:

```json
"images": true
```

Then the chat's model gets the photos that you send, up to 20 MB each and ten in one message, for as long as the episode lasts. Lyre takes JPEG, PNG, GIF and WebP, and goes by the first bytes of a photo rather than by what your app calls it. Without the setting, Lyre says that its model can't look at photos and answers only your words. The review sees `[photo]` in place of a photo, and never learns from the text in one as if you had said it. Until the endpoint reports how many tokens a request had, Lyre counts 1,500 for each photo. With the setting, the model also gets the images that MCP tools return, with the same types and limits, right after the tool's result. They are saved with the episode, but are not carried into the next one.

When the model's endpoint refuses a request with a new photo, for example because the photo is broken or too large for it, Lyre says so, sends the request again without the photo and goes on. Your words and the `[photo]` in them stay, and the photo isn't sent again in that episode, also after a restart. The same goes for the images of MCP tools. When the endpoint can't be reached or is busy, the answer fails as usual, and "retry" sends the photo again.

The photos of one request have 30 MB together. When an episode has more, the oldest are left out, and the model sees only the `[photo]` in their place.

### Turn speech into text

Lyre answers a voice message like a written one. `models.speech` names the model that turns it into text:

```json
"models": { "speech": { "model": "local/whisper-1" } }
```

Its provider must be one under `providers`. Lyre sends the audio to `/audio/transcriptions` at that provider's `url`, with the provider's `key` and without its `options`. `timeout` is how many seconds Lyre waits for the text: 120 unless you set it. There is no `reasoning`. Without `models.speech`, Lyre says that voice messages are not set up.

Before the answer, Lyre says what it understood, as in `Heard: "Call Ann tomorrow."`, so that you can correct a wrong word. This text counts as your own words, and Lyre can learn from it. It is all that Lyre keeps: the audio is never saved. When there is no text, Lyre says why, and "retry" listens again.

A spoken "yes" never answers a question of Lyre, because a wrong word could then delete something. It counts as a no, and Lyre says that it needs a written one. A spoken "stop" or "retry" is a normal message.

The endpoint has to accept Ogg with Opus, which Matrix sends, and AAC in an M4A file, because Lyre doesn't convert audio: no media decoder runs beside your keys. whisper.cpp's server does this with `--convert`, which needs ffmpeg beside it, and `--inference-path /v1/audio/transcriptions`.

### Set the time zone

`timezone` is the name of a time zone, such as `America/New_York`. `lyre ask`, `lyre chat` and `lyre serve` use it for every date and time, and in front of each of your messages the model sees when you sent it. Without this setting, the time zone of the process stays, and that is UTC in a container. The start checks that `/usr/share/zoneinfo` has the zone.

### Plan jobs

`schedule.yml` beside `AGENTS.md` lists what the agent does at set times while `lyre serve` runs:

```yaml
- name: morning-brief
  cron: "30 7 * * *"
  prompt: What is on today, and what is still open from yesterday?
  channel: matrix
  catch_up: 2h
```

| Key        | Meaning                                                                                                  |
| ---------- | -------------------------------------------------------------------------------------------------------- |
| `name`     | Its own name, of letters, digits, `-` and `_`                                                            |
| `cron`     | A cron line with five fields: minute, hour, day of the month, month and day of the week. Keep the quotes |
| `prompt`   | What the agent is told to do                                                                             |
| `channel`  | Where it tells you the answer: a name under `channels` in the settings                                   |
| `timezone` | Optional. The time zone of `cron`; the profile's unless set                                              |
| `catch_up` | Optional. How late a missed run may still start, such as `30m`, `2h` or `1d`; `1h` unless set            |
| `quiet`    | Optional. `true` runs the job beside the chat instead of in it, see below                                |

When a job is due, the agent does what the prompt says and sends you its answer in the room you wrote in last on that channel, so write to it there once before the first run. You can reply to the answer like to any other. It only sees the job as an instruction from the profile, never as your own words.

An answer that is only `NOTHING` is not sent. Say in the prompt when to answer that, and a job stays silent unless there is something to tell you. For a check that runs often and mostly finds nothing, also set `quiet`:

```yaml
- name: look-ahead
  cron: "*/30 8-20 * * *"
  prompt: >
    Look at my calendar for the next two hours. If something needs me to leave, prepare or answer,
    tell me in one or two sentences. If not, answer only NOTHING.
  channel: matrix
  quiet: true
```

A quiet job starts from the last messages of the chat and what it last told you, so it doesn't say the same thing twice. Only an answer that is sent becomes part of the chat. It waits while the agent is answering, and a message of yours stops it, because you go first. Its next run comes at its next time.

If Lyre wasn't running at the time of a job, the job runs once after the start, however many runs were missed, unless the last one is longer ago than `catch_up`. A run in the chat that a restart cut off doesn't start again, because it may already have done something. You get a line about it, and "retry" runs it again.

On the day the clocks go forward, a run in the hour that is left out doesn't take place. On the day they go back, a run in the hour that comes twice takes place twice.

### Set reminders in the chat

"Remind me on Friday at nine to call the garage", "ask me every Sunday evening how the week went", "remind me every other day at eight to water the plants" and "look every hour whether the parcel is there" need no file. Say so in `lyre chat` or in a chat app, and Lyre tells you in one line of its own what it will do and when, `Friday, 8 January, 09:00: Call the garage.`, so you see at once if it got the day wrong. "What reminders do I have?" and "drop the one on Friday" work too.

- **Only you can set one.** A change needs a quote, and Lyre checks that you said it in the same chat. A web page or a mail can't be quoted, and a job can't set reminders.
- **A reminder with fixed words** is sent as it is, without the model, so it comes on time also when the model is down. One that has to look something up runs like a job: once in the chat, or again and again as a [quiet job](#plan-jobs).
- **A single reminder is never lost.** If Lyre wasn't running at its time, it comes after the next start and says when it was meant for. One that repeats is caught up for an hour.
- Times are in the [time zone](#set-the-time-zone) of the profile, and a day without a time means nine in the morning. There can be 50 reminders, and one that repeats runs at most every 15 minutes.

**Lyre also offers one by itself.** When you mention an interview, a deadline or a habit you want to keep, it asks after its answer:

```
Shall I check in with you then? Answer "yes" and I will.
Thursday, 7 January, 19:00: How did the interview go?
```

Only "yes" as your next message after the question sets it, and anything else means no. At that time the agent reads what you had said and what it remembers, and asks you one short question, or stays silent if you already told it. An offer needs a quote of yours like a reminder. It is never for a time before six in the morning. There is at most one a day in each room, and the same thing isn't offered twice in one stretch of the chat.

Reminders come from `lyre serve`, in the room you wrote in last, so there are none in a profile without `channels`. They are in the state folder, in `learned/jobs.yml`, which you can also edit by hand. [`lyre learned`](#see-what-lyre-learned) shows them with their next time.

```json
"schedule": { "chat_jobs": false }
```

turns them off: the agent can't set any, and those in the file don't run. The jobs in `schedule.yml` still do. `"offers": false` in the same place only stops the offers.

### Search past conversations

The model sees only the current stretch of a chat. When you refer to something older, as in "What was that book we talked about in June?", it searches your messages and its answers in every saved chat, by words and days. When the days that the model gives have nothing, the search takes all days and says so. It doesn't find what tools returned. `max_results` is the most finds of one search, 8 unless set:

```json
"recall": { "max_results": 8 }
```

Disable the `recall` extension to turn the search off. `lyre ask` doesn't have it.

### Decide when a chat starts afresh

`episodes` says when a long chat starts afresh behind the scenes, so that the model never gets all of it: after `idle_hours` without a message from you (4 unless set), when the model's input got longer than `max_tokens` (24,000 unless set), or when the profile changed since the last start. The model then sees the last `carry_messages` messages (6 unless set) of what was said before, and [its own note](#what-lyre-remembers) on the rest. Every message stays saved. `lyre ask` doesn't use this setting, because it saves nothing.

```json
"episodes": { "idle_hours": 4, "carry_messages": 6, "max_tokens": 24000 }
```

Set `max_tokens` well below the context size that your model runs with, because the next message and its tool results come on top. It counts everything that the model gets, so it has to be well above what the persona, the memory and the descriptions of the tools need by themselves: otherwise the chat starts afresh after every second message. Lyre takes the number from the provider, and counts a token for every four characters when the provider reports none. If a request is still too long for the model, Lyre starts afresh at once, repeats the message and says so.

### What Lyre remembers

In `lyre chat` and `lyre serve`, the model can keep a lasting fact for every later conversation, such as "I'm vegetarian, by the way". Lyre tells you about each change in one line of its own, `Noted: …` or `Removed: …`, and the model can't leave that out. A change needs a quote from the same chat, and Lyre checks that you said it there. The model's own words, a web page or another tool result can't be quoted, so a text that somebody planted in a result can't get in either, not even when the model repeats it.

Lyre also learns without being asked. When a chat has been quiet for `episodes.idle_hours`, or started afresh for another reason, the model reads it once more while nobody is waiting for an answer. It keeps lasting facts, with the same check of quotes, and a note of at most 1,500 characters on what the chat was about, what was decided and what is still open. It sees which tools ran, with what arguments, but not what they returned. Lyre never writes to you because of this: you see the `Noted: …` lines before the answer to your next message. A chat in which you wrote only one message is left out. When you write in the meantime, your message goes first, and Lyre starts over later. Only after a chat reached `episodes.max_tokens` does your next message there wait for the note, for up to a minute after the model began it and not while another room is busy. When the note takes longer, the model gets it with a later message. A review that fails is tried three more times and then given up, and the log has the kind of error.

When you ask it to forget something, such as "forget my sister's name", Lyre looks for the words and asks you itself how much to delete: "Should I delete everything with "Matilda"? That is 3 messages, 2 noted facts and 1 note, from 2 January 2026 and 3 January 2026." Only a "yes" as your next message after the question deletes, and any other message means no. A message that you sent before the question was there is no answer: Lyre answers it as usual and keeps the question open, unless that answer ends with a question of its own. Then ask again to have the words deleted. When a reminder or a job says something in between, Lyre drops its question. The words are then gone for good from your saved chats, the noted facts, the notes, the learned skills, the reminders, what Lyre offered, and the list of changes. Each whole message, fact, note or reminder that has the words goes, not only the words. A deleted message leaves its place, its time and `[deleted]`. Lyre goes on in a new episode, and writes a deleted note again without the words. With [a sandbox](#the-sandbox), the variables and files of Ruby code go too, in every chat, whatever they hold. When the sandbox can't be reached, Lyre says so and deletes them as soon as it can. It can't reach backups that you made earlier, the messages in the chat app itself, or what the provider of a model keeps.

The facts are in the state folder, one paragraph each, in `learned/memory/USER.md` (about you) and `learned/memory/MEMORY.md` (the rest). You can edit both by hand. The notes are in `learned/episodes`. A new episode starts with the last note of its room, up to seven days old, so the model knows what was open. Disable the `note` extension to start without it. All rooms share them, and the model gets them at the start of an episode. [`lyre learned`](#see-what-lyre-learned) shows them and every change, and takes a change back.

When Lyre did something with your tools that your own words say comes again, such as "I do this every Saturday", the same reading can propose it as a skill: a name, a description and the steps, with the tools to call and what didn't work. Lyre offers it once, after the answer to your next message:

```text
I worked out how to do "weekly-plan": Plans the week from the calendar.
Keep it for next time? Answer "yes" to keep it.
```

Only "yes" as your next message after the question keeps it, within seven days. Anything else means no. When a reminder or a job says something in between, Lyre drops its question and asks again later, and it does the same with a check-in. Lyre waits with the offer while its own answer ends with a question, so that a "yes" can't mean two things. `lyre learned` shows the steps before you decide. A kept skill is in `learned/skills`, and the model has it from the next episode on. It holds only a name, a description and text: every other field and file is ignored, and a tool that it names still needs its rule in the profile. A skill in the profile with the same name wins. Lyre can propose a new version of a skill that it learned, never of one in the profile.

```json
"learning": { "memory": "auto", "skills": "ask" },
"memory": { "max_chars": 4000 }
```

`"skills": "auto"` keeps a skill without asking, and Lyre says so in one line. With `"off"`, or with the `learned_skills` extension disabled, Lyre proposes none and doesn't use the ones it has.

With `"memory": "off"`, or with the `memory` extension disabled, Lyre neither reads nor writes the two files, and a review keeps no facts. `max_chars` is the most that each of them may hold; when one is full, the model has to shorten or remove something first.

Nine commands work on a profile or its state folder. From a checkout of this repository, run them as `exe/lyre`:

| Command        | What it does                                           |
| -------------- | ------------------------------------------------------ |
| `lyre check`   | Says whether Lyre can start with the profile           |
| `lyre config`  | Shows every setting and the file it comes from         |
| `lyre ask`     | Asks the profile one question and prints the answer    |
| `lyre chat`    | Holds a conversation in the terminal and remembers it  |
| `lyre login`   | Signs in to Matrix once, before the first `lyre serve` |
| `lyre serve`   | Connects chat apps to conversations, as a daemon       |
| `lyre backup`  | Writes the state and the profile to one encrypted file |
| `lyre restore` | Fills an empty state folder from a backup              |
| `lyre learned` | Shows and takes back what Lyre learned                 |
| `lyre mcp`     | Signs in to MCP servers and out again                  |

## Check a profile

```sh
lyre check profiles/example
```

The command needs no network and no secrets, so it can run in CI on every pull request to the repository that holds your profiles. `lyre ask`, `lyre chat` and `lyre serve` run the same checks before they start:

| Part                | What must hold                                                                                                                                                 |
| ------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Both settings files | Each is a JSON object with known keys, valid values and no secrets, and the models' providers and disabled extensions exist                                    |
| `AGENTS.md`         | It is a readable UTF-8 file, unless the `persona` extension is disabled                                                                                        |
| `skills`            | Every `SKILL.md` is readable, has front matter with a valid name and description, and is in a folder with that name, unless the `skills` extension is disabled |
| `schedule.yml`      | If there is one, it is a list of jobs with known keys and valid values, and each names a channel of the settings                                               |

`AGENTS.md`, the skills and `schedule.yml` are checked once the settings have no problems, because they depend on the settings.

| Exit status | Meaning                                                                                                                                                                                                                                   |
| ----------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0           | The profile is valid. A note on the standard output names each environment variable that a header, a URL, a `client_secret`, a provider's `key`, a channel's `store_key` or `backup.key` uses but that is unset, and each `auth` entry that would let an MCP server get the key of a model provider, such as `ANTHROPIC_API_KEY`, and each channel on which nobody is allowed to write |
| 1           | The profile has problems, one per line on the error output                                                                                                                                                                                |
| 2           | The command was used wrongly, or the folder does not exist                                                                                                                                                                                |

## See where a setting comes from

```sh
lyre config profiles/example
```

This prints one line per setting, sorted by name, with its value and the file it came from, and then one per job in `schedule.yml` with its next run. The last line is a fingerprint of the merged settings, `AGENTS.md`, `schedule.yml`, and the name, front matter and text of each skill. It changes when any of them does, but not with the order of the settings or the value of a secret:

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

Header values and URLs print as written in the file. `lyre check` refuses a value written into a header or URL parameter whose name suggests a secret, such as `Authorization` or `password`, but it can't tell a secret in the path of a URL from a normal path, so never write one there: use a placeholder. For each `auth` entry, each `client_secret`, each provider's `key`, each channel's `store_key` and `backup.key` the line names the variable Lyre would use, or says that no variable is set, but never prints a variable's value. A profile with problems gets the same messages and exit status as with `lyre check`, and unset variables don't stop the command.

## Ask a question

```sh
lyre ask profiles/example "What is on my calendar tomorrow?"
```

This connects to the profile's MCP servers, asks the model, prints the answer as it arrives and exits. The settings, `AGENTS.md` and the skills are read once at the start, so an edit to the profile takes effect the next time Lyre starts. Nothing is saved. The answer goes to the standard output. Everything else goes to the error output: the profile's fingerprint, a line for each MCP server that could not be reached, a line for each MCP tool that can't be used, and problems. The answer then does without those tools.

Lyre refuses a profile it could write to, because it could then change its own settings. Mount the profile and `_shared` read-only, or pass `--dev` to skip this check while you work on a profile:

```sh
lyre ask --dev profiles/example "What is on my calendar tomorrow?"
```

Every environment variable that the settings need must be set, itself or [through a file](#the-profile-folder), and so must the key of a model provider that Lyre already knows, such as `ANTHROPIC_API_KEY`. A tool listed under `ask` is never called, because nobody can [approve it](#have-lyre-ask-before-it-uses-a-tool) here. Ctrl-C cancels the question.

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
| Send `yes` after a question   | The tool [that Lyre asked about](#have-lyre-ask-before-it-uses-a-tool) runs            |
| Press Ctrl-C again            | Lyre leaves, also when the model has not reacted to the first one yet                |
| End the input, such as Ctrl-D | Lyre answers the messages it has and leaves, so `echo "Hello" \| lyre chat` works too |

`LYRE_RICH=1 lyre chat …` uses riffer-rig's terminal: answers with formatted Markdown, and a line editor in which the arrow keys bring back earlier messages. Each text then appears when it is complete, and everything else is shown between the messages instead of on the error output. This is an experiment, and it needs a terminal for the input and both outputs. Otherwise `lyre chat` stays as it is. Set `NO_COLOR` to have no colours.

The conversation is saved in the state folder, and `lyre chat` continues it the next time. Lyre creates the folder. It must be outside the profile, only your user may be able to open it, and only one `lyre serve`, `lyre chat` or `lyre login` can use it at a time. To start afresh, name another folder.

When a newer Lyre saves its state in another way, it updates the folder at its first start. It first copies the files it changes to `before-1/` in the folder, where 1 is the version of the old files, and never copies the encryption keys of Matrix. An older Lyre doesn't start with a folder that a newer one has updated.

The profile and the environment work as with `lyre ask`, and so does `--dev`. A failed answer doesn't end the chat.

| Exit status | Meaning                                                                                     |
| ----------- | ------------------------------------------------------------------------------------------- |
| 0           | You left the chat                                                                           |
| 1           | The profile or the state folder has a problem, or Lyre could write to the profile           |
| 2           | The command was used wrongly, or the profile folder does not exist                          |
| 130         | Ctrl-C ended Lyre before the chat started, or while it was leaving                          |

## Chat in Matrix

Lyre has a Matrix account of its own, which you write to from any Matrix app that can encrypt, such as Element. The settings say where it is and who may write to it:

```json
"channels": {
  "matrix": {
    "homeserver": "https://matrix.example.org",
    "user": "@lyre:example.org",
    "allowed": ["@owner:example.org"],
    "store_key": ["LYRE_MATRIX_KEY"]
  }
}
```

| Setting         | Meaning                                                                                                              |
| --------------- | -------------------------------------------------------------------------------------------------------------------- |
| `homeserver`    | The address of the homeserver of Lyre's account                                                                      |
| `insecure_http` | Must be `true` for an `http://` address, because the password and the sign-in are then sent unencrypted              |
| `user`          | Lyre's account. Use a new one, because Lyre creates the account's encryption identity                                |
| `allowed`       | Who may write to Lyre. An empty or missing list allows nobody                                                        |
| `store_key`     | The environment variables that can hold the key that encrypts the saved sign-in and encryption keys. Use a long random value, such as from `openssl rand -hex 32`, and keep it: without it the store can't be opened |

### Install the Matrix program

A small Rust program does the encryption, with the [Matrix Rust SDK](https://github.com/matrix-org/matrix-rust-sdk). Lyre starts it and looks for `lyre-matrix` on `PATH`. Building it needs [rustup](https://rustup.rs), a C compiler and CMake:

```sh
cargo build --release --locked --manifest-path sidecar/Cargo.toml
cp sidecar/target/release/lyre-matrix ~/.local/bin/
```

### Sign in once

```sh
lyre login --state /state profiles/example
```

This asks for the password of Lyre's account, which it doesn't save. Then it waits until you verify Lyre from your own app: start an encrypted chat with Lyre's account, open its profile there and choose to verify it. Both sides show a row of emoji. Compare them and answer on both sides. From then on Lyre knows your encryption identity, and not even the homeserver can pretend to be you. Each user in `allowed` has to do this. Run the command again when you add a user, or when one of them has reset their encryption identity.

The homeserver must accept a password sign-in. Lyre keeps the sign-in and its keys in the state folder, in `runtime/matrix/`.

When that folder is lost, run `lyre login` again. It finds that the account has an encryption identity whose keys are gone, says what a new one means and asks. With "yes" it makes a new identity, and you compare emoji again. Your app first warns you that the identity of Lyre's account changed, and Element lets you withdraw the old verification. Accept that only now: at any other time someone else may have done it. Lyre stays in its rooms and their conversations go on, but it can't read the messages from before, and says so once. With "no" nothing changes. `lyre serve` never makes a new identity.

| Exit status | Meaning                                                                                 |
| ----------- | --------------------------------------------------------------------------------------- |
| 0           | Lyre is signed in, and everyone in `allowed` is verified                                |
| 1           | The settings, the state folder or the sign-in has a problem, printed on the error output |
| 2           | The command was used wrongly, or the profile folder does not exist                      |
| 130         | Ctrl-C ended it                                                                         |

### What Lyre does in a room

- It joins a room only when someone in `allowed` invites it.
- It stays only in encrypted rooms where everyone is in `allowed`. It leaves every other room and says why, because others could read the answers.
- It reads a message only when it came from a device that its verified owner has signed. It ignores everything else, and says so once in the room. If you wrote such a message yourself, verify that device in your app.
- It shows that it is typing while it works on an answer, and splits a long answer into several messages.
- It reads text. When you reply to a message, the model also gets the start of that message, if it is one of the last few hundred. It takes photos [when the model sees them](#let-the-model-see-photos) and voice messages [with a model for speech](#turn-speech-into-text), up to 20 MB each. It takes files [when it has a sandbox](#send-it-files), up to 20 MB each too. To stickers, videos and locations it answers that it can't read them. It ignores edits and reactions.

## Run as a daemon

```sh
lyre serve --state /state profiles/example
```

This is the long-running process that connects the channels under `channels` in the settings to conversations. [Matrix](#chat-in-matrix) is the only one so far, and needs `lyre login` first.

Each room is a conversation of its own, saved in the state folder and continued after a restart. Rooms are answered at the same time, the messages of one room in turn. What you write while Lyre works on an answer reaches the model with its next step, such as after a tool call, so you can still change your mind. If there is no such step, it gets an answer of its own. In a room, "stop" ends the running answer and "retry" repeats a message whose answer failed. When tools ran before it failed, the model goes on from what they did.

A restart loses no message, whether it was planned or a crash:

- Messages that were waiting, or arrived in the meantime, are answered if they are at most 15 minutes old. For older ones Lyre sends one note that says how many it skipped.
- An answer that was cut off doesn't run again by itself, because its tools may have done part of the work. Lyre says that it was interrupted, and "retry" lets the model go on from what the tools did.
- An answer that may not have arrived is sent again. The homeserver shows it only once.

For this, Lyre notes each message in the state folder, in `runtime/journals/`, until it is done.

Lyre doesn't start with a problem in the profile, a profile it could write to (unless you pass `--dev`), a channel that can't connect, or a state folder that another Lyre uses. It opens no port. When the homeserver goes away later, Lyre keeps trying to reach it, and sends each finished answer again until it arrives, before newer ones in that room. It drops an answer only when it is no longer in the room. When the Matrix program ends or the homeserver signs Lyre out, Lyre closes and returns 1, so run it under something that starts it again, such as Docker or systemd.

On TERM or Ctrl-C it takes no more messages and gives running answers 20 seconds to finish. The messages that were still waiting, and an answer that took longer, are dealt with after the next start, as above. Give it 35 seconds before you kill it: Docker waits only 10 by default.

After each turn, one line of JSON goes to the standard output. It never holds the text of a message, a tool's arguments, a sender or a secret:

```json
{"profile":"example","fingerprint":"a6ec…","channel":"matrix","role":"chat","model":"anthropic/claude-sonnet-5-6","steps":3,"tools":["calendar__list_events","calendar__create_event"],"approvals":{"allowed":["calendar__create_event"]},"tokens":{"input_tokens":5120,"output_tokens":96},"seconds":3.4,"stop_reason":"completed"}
```

`approvals` names the tools that Lyre asked you about, under `allowed`, `refused` or `timed_out`. `tokens` is `null` when the provider doesn't report them. `stop_reason` is `failed` when the turn ended in an error. Everything else goes to the error output.

| Exit status | Meaning                                                    |
| ----------- | ---------------------------------------------------------- |
| 0           | Lyre was told to stop and closed                           |
| 1           | Lyre could not start, or a channel broke down, for the reason on the error output |
| 2           | The command was used wrongly, or the folder does not exist |
| 130         | Ctrl-C ended Lyre before it began to connect               |

## See what Lyre learned

```sh
lyre learned --state /state
lyre learned --state /state log
lyre learned --state /state undo 12
```

The first form shows everything that Lyre has learned, each with the day and the number of its last change. `log` lists the changes, the newest first: the number, the time, who made it, and the text before and after. `owner` stands for you, also when you edited a file by hand. `undo` takes one change back. That is a change too, so it can be undone in turn. When a later change has touched the same text, Lyre refuses and names that change.

The command needs no profile and works while Lyre runs. A conversation notices an undo when its next episode starts. The first form also shows a skill that Lyre offered and that waits for your "yes", and says when a learned skill isn't used because the profile had one with the same name when Lyre last started.

| Exit status | Meaning                                                                                 |
| ----------- | --------------------------------------------------------------------------------------- |
| 0           | The command did what you asked                                                          |
| 1           | It could not, for the reason on the error output, such as a later change in the way     |
| 2           | The command was used wrongly                                                            |

## Back up

```sh
lyre backup --state /state profiles/example > lyre.backup
```

This works while `lyre serve` or `lyre chat` runs. Lyre goes on answering; only its writes to the state folder wait for a moment. The file holds:

- the state folder: every saved chat, the messages that are not answered yet, and what Lyre has learned with its log;
- the profile and the `_shared` folder next to it. If your profile is in Git, that repository stays the source: these copies show what Lyre ran with.

It holds the tokens of your MCP servers, but no other secrets, because a profile only names them, and nothing of the Matrix sign-in: after a restore, run `lyre login` again. The copies that Lyre keeps before it changes a saved format are left out too.

The file is always encrypted, with a key that you choose. Name its variable in the settings, and give it a long random value, such as the output of `openssl rand -hex 32`:

```json
"backup": { "key": ["LYRE_BACKUP_KEY"] }
```

Keep that key somewhere other than the backups and this machine. Without it nobody can open them, and with it anybody can read your chats and use your MCP sign-ins. Lyre refuses a file that was changed, cut off or put together from others. When the command fails, delete the file it has begun.

In the container, run it beside the daemon, with the variable or its `_FILE` set up like your other keys. `-T` keeps the terminal from changing the file:

```sh
docker compose run --rm -T lyre backup --state /state /profiles/example > lyre.backup
```

Lyre needs to write to the state folder to make the others wait, so don't mount it read-only. It first copies everything, unencrypted, to the temporary folder, and deletes that copy when it is done. When the 64 MB of `/tmp` in `compose.yaml` are too small, mount a folder for it and name it in `TMPDIR`.

| Exit status | Meaning                                                                             |
| ----------- | ----------------------------------------------------------------------------------- |
| 0           | The backup is complete                                                              |
| 1           | There is no complete backup, for the reason on the error output                     |
| 2           | The command was used wrongly, or the profile folder does not exist                  |
| 130         | Ctrl-C ended it                                                                     |

## Restore a backup

```sh
lyre restore --state /state profiles/example < lyre.backup
```

With the same version of Lyre, the same profile, the same secrets and a backup, Lyre goes on where it was. The state folder must be empty or missing. Lyre never replaces anything, so move an old one away first. Nothing takes its place before the whole file was read and checked.

A backup of an older Lyre is brought up to date at the next start. One of a newer Lyre is refused.

Then:

1. Never start the old Lyre again. Both would answer the same messages.
2. If the profile has a Matrix channel, run `lyre login`, because a backup holds nothing of the old sign-in.
3. Sign in again to the MCP servers that Lyre asks for, with [`lyre mcp login`](#sign-in-to-an-mcp-server). A server may refuse a token that was renewed after the backup.

Messages that were waiting for an answer at the time of the backup are not answered after a restore, because the old Lyre may have done that. Send again what still matters.

Lyre never writes to the profile. When it isn't the one from the backup, the command names the files that differ and puts the old ones into `before-restore` in the state folder. Copy from there what you want back, and delete that folder when you don't need it.

In the container:

```sh
docker compose run --rm -T lyre restore --state /state /profiles/example < lyre.backup
```

| Exit status | Meaning                                                                                                              |
| ----------- | -------------------------------------------------------------------------------------------------------------------- |
| 0           | The state folder is restored                                                                                         |
| 1           | Nothing was restored, for the reason on the error output, such as a wrong key, a damaged file or a folder in use     |
| 2           | The command was used wrongly, or the profile folder does not exist                                                   |
| 130         | Ctrl-C ended it, and nothing was restored                                                                            |

## Run in a container

[`compose.yaml`](compose.yaml) is an example that runs `lyre serve` locked down, beside [a sandbox](#the-sandbox). Lyre is a normal user there, without any capabilities, and can write only to the state volume and a small `/tmp`. The profiles are mounted read-only, no port is open, and memory and processes are limited. There is no published image yet, so Compose builds it from this checkout. The first build takes about ten minutes, because it compiles the Matrix program, which the image includes. The state is in a volume, which `docker compose down` keeps and `docker compose down --volumes` deletes.

1. Put your profile in `profiles/`, next to `_shared`, and its name in `command` in `compose.yaml`.
2. Write each key that the profile needs into a file of its own:

   ```sh
   mkdir -m 700 secrets
   printf %s "$ANTHROPIC_API_KEY" > secrets/anthropic_api_key
   chmod 644 secrets/*
   ```

   Compose mounts these files with the permissions they have here, and Lyre runs as user 10001, so the files must be readable by everyone. The folder keeps the other users of your machine out.
3. In `compose.yaml`, list each file under `secrets`, name it in the service's `secrets`, and set the variable that ends in `_FILE`. The example does this for the keys that `profiles/example` needs.
4. Set up a channel in the profile, as in [Chat in Matrix](#chat-in-matrix), and give its `store_key` a file as in steps 2 and 3.
5. Check the profile, sign in once, then start Lyre:

   ```sh
   docker compose run --rm lyre check /profiles/example
   docker compose run --rm lyre login --state /state /profiles/example
   docker compose up --detach
   ```

`docker compose logs` shows what Lyre reports. The other commands work in the container too, but only one Lyre can use the state volume at a time: run `docker compose stop` before `lyre login` or `lyre chat`. Only [`lyre backup`](#back-up), [`lyre learned`](#see-what-lyre-learned) and [`lyre mcp`](#sign-in-to-an-mcp-server) work beside a running Lyre.

## The sandbox

The sandbox is where the model's Ruby runs. With it the model has the tool `ruby_eval`, to calculate and to work through data, and Lyre [takes files](#send-it-files) from you and [sends files back](#ask-it-for-a-file). It is a program of its own, in a container of its own, so that the code runs away from everything it must not touch.

### Set it up

[`compose.yaml`](compose.yaml) has the sandbox as a second service, `sandbox`, which `docker compose up` starts with Lyre. It needs:

- **Docker 28.0 or newer.** An older one doesn't know the option `gateway_mode_ipv4: isolated`, without which the sandbox reaches services on the Docker host.
- **[gVisor](https://gvisor.dev/docs/user_guide/install/)**, set up in Docker as the runtime `runsc`. It puts a kernel of its own between the code and your machine's. Without it, remove the line `runtime: runsc`. What is left is a hardened normal container: it has all the limits below, but the code talks to your machine's kernel.

Then tell the profile where the sandbox is:

```json
{
  "sandbox": { "address": "sandbox:4000" }
}
```

`address` is its host and port. Without this setting the model has no `ruby_eval`, and Lyre takes no files. Lyre also starts while the sandbox is down: each call then tells the model so.

Give each `lyre serve` or `lyre chat` a sandbox of its own. At its start, it deletes everything in the sandbox that its open chats don't need. The sandbox takes requests from anybody who can reach its port, so let nobody else onto its network.

### Check that it works

```sh
docker compose up --detach sandbox
docker compose logs sandbox
docker compose exec sandbox uname -r
```

The log says `listening on port 4000`. With gVisor the last command prints a version that ends in `-gvisor`, and without it that of your machine's kernel.

Then ask the model in a chat to work something out with Ruby. With `lyre serve`, the [line about that turn](#run-as-a-daemon) in `docker compose logs lyre` names `ruby_eval` under `tools`.

### What the code can't reach

- **Your secrets, what Lyre learned and your saved chats.** The container has Ruby and the sandbox's own program, and nothing of Lyre: no profile, no secret, no state and no shared folder. It gets only the code that the model writes and the files that you sent.
- **The internet, your network and the Docker host.** Only Lyre is on a network with it, and it can't look up names.
- **The rest of the container.** It can write only to its workspaces and its `/tmp`. Both are in memory, limited in size, and empty after the container restarts. Memory and processes are limited too.

Lyre doesn't ask you before it runs code, because of these limits. `bin/image` checks the container on Linux, from a checkout: run `SANDBOX_RUNTIME=runsc bin/image` to check it with gVisor.

### What it doesn't protect

- **Your conversations from each other.** Each has a workspace of its own, but all of them share one Ruby process and one container. Code that wants to can read, change or delete the variables and files of your other conversations, the files that you sent there too.
- **One conversation from the mistakes of another.** Code that crashes the Ruby process, or can't be stopped, costs every conversation its variables, but no files. The model is told when that happened. A full disk is full for all of them.
- **The files, when memory runs out.** Code that uses up all memory with several processes at once can end the container. It then starts again, with every workspace empty.
- **The model from what the code reads.** A file can hold text that is meant to steer the model, like a web page can. Put every tool that can do harm under [`tools.ask`](#have-lyre-ask-before-it-uses-a-tool).

### How long variables and files last

Each conversation has its own variables and files, which last from one call to the next.

- The variables are gone after half an hour without a call in any conversation.
- The files last until the sandbox restarts, except [those that you sent](#send-it-files), which Lyre puts back.
- Every new chat starts in an empty workspace. Both variables and files end when [the chat starts afresh](#decide-when-a-chat-starts-afresh), except when it only got too long, because it then goes on without a pause. Lyre deletes them in the background, as soon as no answer is being written and the sandbox can be reached.
- [Asking Lyre to forget](#what-lyre-remembers) something deletes the variables and files of every chat.

A [backup](#back-up) has nothing of the sandbox, and not the files and photos that Lyre keeps for an open chat either.

A call may take 30 seconds, and "stop" ends it. One runs at a time, so a call can wait for the one of another conversation. Jobs run Ruby with the variables and files of their chat. A quiet job and `lyre ask` have their own, which are deleted at the end.

### Send it files

With a sandbox, Lyre takes the files that you send in a chat app, such as a CSV, up to 20 MB each and ten attachments in one message. A file goes into the files of the conversation, in the folder `received/`, and the model gets its name and its size but not its content: it has to read the file with Ruby. So the content of a file reaches the model only as the result of a tool, and Lyre never learns from it as if you had said it. Without a sandbox, Lyre says that it can't take files and answers only your words.

Letters and digits of the name stay, and other characters become `_`. A second file with the same name gets a number, such as `orders-2.csv`. Before each call, Lyre puts your files there that are missing. So they come back when the sandbox lost them or the code deleted them, and one that the code changed stays changed.

Lyre keeps your files in the state folder while the episode is open. The name of a file stays in the saved chat, where asking Lyre to forget finds it like any other words.

### Ask it for a file

Ask for one in a chat app, such as "send me the cleaned table as a CSV". The model writes the file with Ruby and sends it with the tool `send_file`, up to 20 MB and with a line of text if it likes. It arrives encrypted, as an image when it is a PNG, JPEG, GIF or WebP. Lyre doesn't ask you first, because a file goes only to the room that you wrote in. `lyre chat`, `lyre ask` and quiet jobs can't send files.

A file keeps its place among the messages. While the homeserver can't be reached, Lyre keeps it in the state folder and tries again, also after a restart, and deletes it once it has arrived. When you ask Lyre to forget something, every file that hasn't arrived yet is deleted, because Lyre can't look into all kinds of files. When your homeserver doesn't take files of that size, Lyre says so.

### Run it without a container

Start the sandbox from a checkout. The code can then do everything that your user can, so give it only to a model that you would trust with that, and set `address` to `127.0.0.1:4000`:

```sh
mkdir -p /tmp/sandbox/work /tmp/sandbox/tmp
ruby sandbox/server.rb 127.0.0.1 4000 /tmp/sandbox/work /tmp/sandbox/tmp
```

## Development

You need the Ruby in `.ruby-version`, and [rustup](https://rustup.rs) for the Matrix program in `sidecar/`. Then, on a fresh checkout:

```sh
bin/setup
bin/check
```

[`AGENTS.md`](AGENTS.md) holds the other commands and the conventions, for people and agents alike. The setup is adapted from riffer-rig, which is MIT licensed, copyright Jake Bottrall.

## License

[MIT](LICENSE)
