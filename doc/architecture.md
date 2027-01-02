# Architecture

Lyre is a personal chat agent: it listens on chat channels (Matrix, or the
terminal), sends messages to a tool-calling model, and learns from each
conversation between them. This document maps the moving parts and how data
flows between them. The authoritative, fine-grained description of every
component lives in [AGENTS.md](../AGENTS.md); this is the ten-minute version.

## The big picture

```
        terminal                Matrix
           |                       |
        CLI::Chat            Channel::Matrix (Rust sidecar)
           |                       |
           +--------> Daemon <-----+
                       |
              Router per channel
                       |  one Actor per room
                       v
                 Conversation ----> model (via riffer-rig runtime)
                       |                  |
                       |            MCP servers, extensions (tools)
                       v
                   State folder  <---- Background work (review, quiet jobs)
                 (sessions, journal, learned/)
```

Everything runs in one Ruby process (`lyre serve` or `lyre chat`), plus the
Rust sidecar that handles Matrix. There is no database: all persistence is
append-only JSONL files in the state folder.

## Core concepts

- **Profile** — a folder with the agent's settings (`settings.json`), persona
  (`AGENTS.md`) and skills. `Lyre::Profile` is the only code that knows where
  a profile's files are. `Lyre::Config` loads and checks it; problems end the
  start as one `Lyre::Invalid`.
- **State folder** — everything Lyre saves: session transcripts, the journal,
  and `learned/` (memory, reminders, skills). `Lyre::State` is the only code
  that writes there, and it keeps other processes out with a lock.
- **Episode** — one session file of a conversation, opened by a message and
  closed with a reason (`quiet`, `full`, `changed`). The next message starts a
  new episode carrying over what `Lyre::History` picks. Episodes are the unit
  of context and of learning.
- **Turn** — one request/response cycle with the model. A turn answers all
  messages that arrived while it ran, and can be retried as a whole.
- **Extension** — a pluggable piece of the runtime (memory, reminders,
  skills, recall, MCP...). `Lyre::Extensions::ALL` lists them; each `load`
  reads what it needs from the profile and `build` makes it for one runtime.

## Components

### Entry points (`Lyre::CLI`)

`exe/lyre` passes arguments and streams to `Lyre::CLI.start`, which dispatches
to a command: `chat` (terminal), `serve` (daemon on channels), `ask` (one
question, saves nothing), `login`, `backup`/`restore`, `learned`, `check`,
`config`.

### Agent and runtime (`Lyre::Agent`, `Lyre::Conversation`)

`Lyre::Agent.open` puts a profile's agent together: it loads the config,
registers the model providers once per process, and connects the MCP servers.
`#build_runtime` gives each conversation its own runtime (model + tools from
the extensions), which the caller closes.

`Lyre::Conversation` runs each turn: it builds the prompt from the episode's
messages, asks the model, runs its tool calls, and saves what happened. Before
each request it folds in owner messages that waited (`Lyre::Joining`).

### Actor (`Lyre::Actor`)

One actor per room, on its own thread, answers that room's messages one at a
time and handles "stop", "retry", failures and closing. It owns the
conversation and serializes turns, so a room never runs two turns at once.

### Daemon (`Lyre::Daemon`)

`lyre serve` starts one `Lyre::Daemon::Router` per channel. The router checks
the allow-list, starts one actor per room, and recovers unfinished work from
the journal before taking anything new. Answers flow back out through
`Lyre::Daemon::RoomOutput` into the room's `Lyre::Daemon::Outbox`, which sends
texts in order on its own thread and retries until they arrive — a turn never
sees a failed send.

### Channels (`Lyre::Channel`)

A channel implements `Lyre::Channel::_Channel`: `start` receives messages and
position updates from one thread, `send_text` sends (called from many room
threads at once), `fetch_attachment` gets a photo or recording whose reference
came with a message, `stop`/`close` end it. The Matrix channel talks to the Rust
sidecar in `sidecar/` over JSON lines (`sidecar/src/protocol.rs`); everything
that decides whom to trust (message checks, room safety, login emoji) lives in
the Rust program, which also downloads and decrypts attachments.

### Background work and jobs (`Lyre::Background`, `Lyre::Daemon::Jobs`)

`Lyre::Background` does what nobody waits for, one piece at a time on one
thread: reviewing closed episodes, closing episodes whose quiet hours are over,
and due quiet jobs. It starts nothing while a turn runs anywhere, and a
message cancels what runs (cancelled work comes back later). `Lyre::Daemon::Jobs`
starts scheduled jobs on their own thread so background work never delays
them; quiet jobs run through `Lyre::SideTurn`, a turn that saves nothing.

### Learning (`Lyre::Review`, `Lyre::State::Learned`)

When an episode closes, `Lyre::Review` (background work) reads it — without
tool results, so a planted text can't come from there — and proposes changes:
memory facts, a note for the episode, reminders, at most one skill. Changes
go through `Lyre::State::Learned`, the only writer of `learned/`: every edit
names the text it replaces (a stale edit is refused, not an error), and
unfinished changes are completed after a crash. `Lyre::Offers` asks the owner
before something is kept; a "yes" as the next message accepts.

### Questions (`Lyre::OpenQuestion`)

Each conversation has at most one open question, from an offer, from the
`forget` tool or about a tool call. Only a message of the owner that arrives after the question was
delivered can answer it, so a "yes" can only mean the question they have seen.

### Approvals (`Lyre::Mcp::AskingServer`)

A tool under `tools.ask` gets an `AskingServer` in place of its MCP server. It
asks before it passes a call on, and the call waits inside the running turn, so
the model gets the real result. The "yes" never becomes a message of the chat.
Any other message means no and joins the turn. The wait also ends after
`approvals.timeout`, with "stop", and when Lyre closes: the turn then counts as
interrupted. Only a turn that the owner started can ask. Jobs, quiet runs,
reviews and `lyre ask` get the answer that nobody can approve the call.

### Forgetting (`Lyre::Forgetting`, `Lyre::State::Eraser`)

The `forget` tool only asks; `Lyre::Forgetting` has Lyre confirm with the
owner, and `Lyre::State::Eraser` is the only code that deletes words. It
rewrites each `.jsonl` file that holds them, keeping only fields that name a
thing rather than say something.

## Data flow

### A message's journey

```
channel message
  -> Router (allow-list, journal recovery)
  -> Actor of the room (serializes turns)
  -> Conversation: prompt = episode messages + waiting owner messages
  -> model (riffer-rig runtime: extensions' system prompt + tools, MCP tools)
  -> tool calls run, results return to the model
  -> answer saved to the episode (Lyre::State::Transcript)
  -> RoomOutput -> Outbox -> channel send_text
  -> Journal marks the cause answered
```

### Restarts

The journal (`Lyre::State::Journal`, one file per channel) records every
incoming cause until its texts have arrived, and every outgoing text until it
has arrived. On start, the router recovers what is open — unanswered causes
are answered again, unsent texts are sent again — before it takes something
new. Positions are noted only after the messages before them, so after a crash
they come again and the journal already knows them.

### Learning loop

```
episode closes
  -> Background picks it up (Lyre::Review::Source)
  -> review model reads the episode, drafts changes (Lyre::Review::Draft)
  -> changes saved as one Learned change (source `review`)
  -> next episode's prompt includes memory + the previous episode's note
```

## Where things live

| Path | What |
| --- | --- |
| `lib/lyre/cli.rb` | Commands and their wiring (composition root) |
| `lib/lyre/agent.rb`, `runtime.rb`, `providers.rb` | Profile -> configured runtime |
| `lib/lyre/actor.rb`, `conversation.rb`, `turn.rb` | One room's turns |
| `lib/lyre/daemon/` | Routers, outboxes, jobs, reminders |
| `lib/lyre/channel/`, `sidecar/` | Channel contract; Matrix in Rust |
| `lib/lyre/state/` | All persistence: sessions, journal, learned, eraser |
| `lib/lyre/extensions/`, `review/`, `reminders.rb`, `offers.rb` | Tools and learning |
| `sig/` | RBS signatures, mirroring `lib/` |
| `test/lyre/` | Tests, mirroring `lib/`; `test/end_to_end_test.rb` runs `lyre serve` against fakes |

## Conventions that shape the code

- Contracts are RBS interfaces in `sig/`, never abstract base classes; Lyre
  defines no class for another to inherit from.
- Collaborators are injected, typed as the smallest interface that is actually
  used; concrete wiring happens at the entry points.
- Side effects sit behind clear boundaries: `Lyre::State` for disk, channels
  for the network, `Lyre::Config#env` for secrets.
- Exceptions are not control flow: refusals and early returns come back as
  values (`Lyre::Invalid`, `Lyre::State::Learned::Refused`, ...).
