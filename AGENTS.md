# riffer-lyre

A personal chat agent built on [riffer](https://github.com/janeapp/riffer) and [riffer-rig](https://github.com/bottrall/riffer-rig). The setup and these conventions follow riffer-rig's, except that rubyfmt formats the code and every type lives in `sig/`.

## Commands

Everything runs through its `bin/` script, never a tool directly (`rake`, `rubocop`, `rubyfmt`, `steep`, `rbs`).

| Script                     | What it does                                                                    |
| -------------------------- | ------------------------------------------------------------------------------- |
| `bin/setup`                | Install dependencies on a fresh checkout                                        |
| `bin/test [paths]`         | Run the tests; pass files to run only those                                     |
| `bin/lint [--fix] [paths]` | Check lint and formatting; `--fix` fixes what it can                            |
| `bin/typecheck`            | Lint the signatures and type-check the code                                     |
| `bin/build`                | Build the gem and check it loads and runs                                       |
| `bin/sidecar [--fix]`      | Check the format and lint of the Rust program in `sidecar/`, and run its tests   |
| `bin/image`                | Build the container image and check how it runs in Compose; needs Docker         |
| `bin/check`                | `bin/lint --fix`, `bin/typecheck`, `bin/test`: run before calling a change done |
| `bin/ci`                   | Run what CI runs, except `bin/image`, without fixes: run before pushing         |

## Picking up an issue

Work is tracked in GitHub issues, grouped by milestone. Links between issues say what must be merged first.

1. **Find one that is ready.** This lists the open issues of all milestones that nothing blocks and nobody has claimed:

   ```sh
   gh api "repos/cloetzi/riffer-lyre/issues?state=open&milestone=*&per_page=100" --jq '
     .[] | select(.pull_request == null and .issue_dependencies_summary.blocked_by == 0)
         | select([.labels[].name] | any(. == "in progress" or . == "upstream: riffer") | not)
         | "#\(.number) \(.title) [\([.labels[].name] | join(", "))]"'
   ```

   `model: small` marks a fully specified issue. `model: strong` marks one that needs judgement about concurrency, security or design: leave it to a stronger model.

2. **Claim it** before you start, so no other session takes it:

   ```sh
   gh api repos/cloetzi/riffer-lyre/issues/NUMBER/labels -f "labels[]=in progress"
   ```

3. **Do what the issue says and nothing under its "Out of scope".** If it contradicts the code or a gem, or leaves a real choice open, comment on the issue with what you found and ask, rather than guess.
4. **Open a pull request** with `Closes #NUMBER` in its body. Merging it closes the issue and unblocks the ones that wait for it. If you stop without a pull request, remove the `in progress` label.

### Bugs in riffer and riffer-rig

Record a bug you find in riffer or riffer-rig as an issue in this repository, not in theirs. Label it `upstream: riffer` and give it no milestone. Say what the bug is and which versions have it, how to reproduce it, what Lyre does to work around it, and what to change here once it is fixed. A workaround in the code links to that issue in a comment.

Issues with this label are not tasks to pick up: they stay open until the fix is released and the workaround is gone.

### Ruby version

The Ruby in `.ruby-version` is newer than what some machines ship. If `ruby -v` differs and rbenv is there, build it once. It takes a few minutes:

```sh
version=$(cat .ruby-version)
curl -fsSL "https://cache.ruby-lang.org/pub/ruby/${version%.*}/ruby-$version.tar.gz" | tar xz -C /tmp
(cd "/tmp/ruby-$version" && ./configure --prefix="$(rbenv root)/versions/$version" --disable-install-doc && make -j"$(nproc)" && make install)
```

If `ruby -v` still shows the old version afterwards, another Ruby comes first on `PATH`. Put the new one in front, in every new shell (some agents start one for each command):

```sh
export PATH="$(rbenv root)/versions/$(cat .ruby-version)/bin:$PATH"
```

## Layout

- **Entry point.** `lib/lyre.rb` sets up Zeitwerk (file paths match constant names) and defines `Lyre`. Code uses the compact style (`module Lyre::Some::Thing`). `lib/lyre/version.rb` assigns `Lyre::VERSION` without opening the module (Zeitwerk autoloads it), and the gemspec reads the version out of the file rather than requiring it.
- **Command.** `exe/lyre` makes UTF-8 the encoding of files and arguments, whatever the locale, and passes the arguments, streams and environment to `Lyre::CLI.start` (`lib/lyre/cli.rb`), which returns the exit status.
- **Agent.** `Lyre::Agent.open` puts a profile's agent together for a command: it refuses a writable profile, connects the MCP servers once and closes them after its block. `#build_runtime` gives each conversation its own runtime, which the caller closes, and `#rebuild_runtime` gives an open one other tools.
- **Models.** `Lyre::Config#model` gives the model of a role: `chat`, or one of `Lyre::Config::Schema::ROLES`, which `models` in the settings names. `Lyre::Agent.open` has `Lyre::Providers` register the providers and check the keys of every role once, for the whole process, and `#build_runtime` takes the role.
- **Extensions.** `Lyre::Extensions::ALL` lists every extension by its name in `extensions.disabled`. Each one's `load` reads what it needs from the profile and returns a `Lyre::Extensions::Loaded`: `contents` counts into the fingerprint, and `build` makes the extension for one runtime. A disabled one is not loaded, so none of its files are read.
- **MCP servers.** `Lyre::Mcp::Server` keeps one server's connection and its tool list. It reads the list again after every reconnect and when `Lyre::Conversation` starts an episode, because the prompt is new then anyway, and keeps trying in the background to connect a server that was down at the start. `Lyre::Conversation` compares the usable tools before each turn, rebuilds its runtime only when they changed, because a change makes the model's prompt cache useless, and tells the owner once which tools are missing and once that they are back.
- **Conversation.** `Lyre::Actor` takes one conversation's messages and answers them one at a time on its own thread, and handles "stop", "retry", failures and closing. A turn can also come from something else than a message, with another source in its `Lyre::Prompt`, and `#say` writes a text of a job without asking the model. `Lyre::CLI::Chat` gives it the lines typed in the terminal. `Lyre::Conversation` runs each turn, saves it and continues from what was saved. Before each request to the model it asks the actor for messages of the owner that wait, adds them and saves each with its origin (`Lyre::Joining`). A turn that the owner didn't start takes none, and neither "retry" nor what waits behind it joins. The turn answers all its messages at once, and "retry" repeats it with all. `Lyre::State::Episodes` splits the chat into episodes, one session file each. It knows which one is open and when it was last used, and closes it with a reason: `quiet` after the quiet hours, `full` when the last request had more tokens than the profile allows, which `Lyre::ContextSize` tells, or when the model refused it as too long, `changed` when the profile is another one since a restart. The next message starts a new one with the last messages that `Lyre::History` picks. `Lyre::FullContext` recognises a full context in a provider's error. `Lyre::Turn` passes what a turn writes to a `Lyre::Turn::_Output`, which each place that shows answers implements, together with the rest of `Lyre::Actor::_Output`. Each message comes with its own output, and `done` says that nothing more follows. The rescues of the actor and of the background work are the only ones that catch every `StandardError`, and they log the error's class, never its text. An error that it does not catch ends the conversation: `Lyre::Worker` runs its thread and the one that reads from a channel, and tells such an end, so that the daemon closes with an error rather than staying silent.
- **Daemon.** `Lyre::Daemon.run` starts the channels, waits for a signal and closes: the channels stop receiving, the jobs and the background work end, the routers close the actors, then the outboxes, and only then the channels close, because running turns still send their answers. Each channel has a `Lyre::Daemon::Router`, which checks the allow-list before anything else reads a message, and starts one actor for each room. Its `#run` starts a turn that no message started and its `#say` says a fixed text, both in the room that the owner wrote in last, and both can be called from any thread. `Lyre::Daemon::RoomOutput` notes what a turn writes and hands it to the room's `Lyre::Daemon::Outbox`, which sends the texts in their order on its own thread and tries again until each has arrived or its room is gone, so no turn ever sees a failed send. Of a job's turn it sends only the last text, and not even that when `Lyre::Silence` says that it is only `NOTHING`. `Lyre::Daemon::TurnLog` writes names and numbers only, never what a message, tool call or sender says.
- **Background work.** `Lyre::Background` does what nobody waits for on one thread, one piece at a time, for `lyre serve` and `lyre chat`. Many owners have one model on one GPU, so it starts nothing while a turn runs in any room, and a message cancels what runs. There is one exception: the next answer after a `full` episode needs its note, so before each turn the actor calls `#settle`, which lets the review of that episode run and waits for it, for a minute at most. Only a message in another room cancels that review. Each actor says when it is busy and when it is idle. `Lyre::Background` closes the episodes whose quiet hours are over, also when nobody writes, and does the `Lyre::Background::_Work` that its `Lyre::Background::_Source`s have due. Cancelled work comes again at the next quiet moment, so it saves nothing before it is finished. Failed work is tried three more times with growing pauses, and then told to give up. `Lyre::State::Conversations` holds the one `Lyre::State::Episodes` of each conversation that its actor and the background work share, and the closed episodes that have no `Lyre::State::Review` yet.
- **Jobs.** `Lyre::Daemon::Jobs` starts the jobs of the chat at their time, on a thread of its own, so that no background work delays them. Then it lets the quiet ones run: `Lyre::Daemon::QuietJobs` is a source of the background work, whose `Lyre::Daemon::QuietRun`s ask through `Lyre::SideTurn`, a turn beside the chat that saves nothing, and say in the chat only what the owner should know. In that order, because a job of the chat cancels background work like a message, and a cancelled quiet run doesn't come again. A quiet job that is due makes other background work give way. `Lyre::State::LastRuns` notes a run when it starts, so a restart never runs it twice.
- **Restarts.** `Lyre::State::Journal` has one file for each channel and three parts. `Incoming` has each cause of a text until all its texts have arrived: a message, a run or a fixed text of a job, with the prompts of its turn once that started, the turn that it joined, and whether it is answered. All causes of one turn are answered together and recovered together. It also knows the room of the last message. `Outgoing` has each text until it has arrived, in the order of sending, with its cause, its room and an id of its own, so sending it twice shows it once. The last text of an answer is marked, and it counts its cause as answered, which tells an answer that only has to be sent again from a turn that was cut off. An outbox starts with the waiting texts of its room, whatever caused them. `Recent` has the start of the last messages in both directions by the chat app's id, so that the model can see what a reply is about, apart from the owner's own words. The position of the channel is noted after the messages before it, and only when it or the messages are new, so after a crash they come again, and the journal knows them. The router recovers what is open before it takes something new.
- **Channel.** A channel implements `Lyre::Channel::_Channel`. `start` gets the position to go on from, returns once it is connected, or raises `Lyre::Invalid`, and calls its block with each message, always from the same thread. The text of a message holds only what its sender wrote, and `reply_to` the id of the message that it is a reply to. It calls `moved` with a new position after the messages before it, from that thread too. It calls `broken` when the channel ends by itself later, and the daemon then closes. `send_text` is called from the threads of the rooms, several at a time, and raises `Lyre::Channel::NotSent` when the text was not sent, or `Lyre::Channel::RoomGone` when it never can be, because Lyre is no longer in the room. It gets an id, must show a text that is sent twice with the same id only once, and returns the ids that the chat app gave to its parts. After `stop` no message and no position arrives, but texts can be sent until `close`. Both are also called when `start` raised.
- **Matrix.** `Lyre::Channel::Matrix` talks to `lyre-matrix`, the Rust program in `sidecar/`, with one JSON object per line: `sidecar/src/protocol.rs` lists them all. `test/fixtures/matrix_protocol/` has an example of each, which the tests of both languages read and compare, so a new or changed line is added there. `Lyre::Channel::Matrix::Sidecar` starts and ends it, for `lyre serve` and `lyre login`. Everything that decides whom to trust is in the Rust program: it only passes on messages that it could check. `message.rs` reads and checks a message, `room.rs` decides which rooms are safe, and while one can't be checked its messages wait and the position stays, `account.rs` signs in, `login.rs` compares emoji, and `serve.rs` receives and sends.
- **State.** `Lyre::State` is the only code that writes to the state folder, except that a channel's program writes to the folder that `#channel_folder` gives it. `Lyre::State.open` keeps every other daemon, chat and login out of it until its block ends. `Lyre::State.open_beside` is for a command that works while one of them runs: `Lyre::State::Beside#hold_writes` keeps every write waiting while its block copies the folder. For this, each append, rename and delete goes through `Lyre::State::WriteLock#share`, and one that waits for more than a few seconds fails like any other failed write. `Lyre::State::Transcript` saves each message with its time and its source: `owner`, `model`, `tool`, `lyre` or `job`. The source comes with the `Lyre::Prompt` of whoever starts the turn, never from the kind of message, because Lyre may learn only from the owner's words. A message of the owner also has `ref`, the channel's id of it, and `said`, their own words, when the text for the model holds more. A text that a job has said is a message of the `assistant` with the source `job` and the job's name, and doesn't keep an episode open. A `Lyre::State::Line` is a line that Lyre wrote into the chat, and a `Lyre::State::Withdrawal` takes a message out of the history that "retry" sends again. A session file starts with its header and a `Lyre::State::Episode`, which names the conversation, the episode before it and the fingerprint of the profile. A `Lyre::State::Closing` ends it. An episode that another one follows counts as closed also without. Messages carried over from that one have `carried: true`.
- **What Lyre learned.** `Lyre::State::Learned` is the only way to `learned/`: the memory files, the reminders, a note for each episode, the learned skills, and `log.jsonl` with every change. Everything there is a list of texts: an entry in a memory file, an item of `jobs.yml`, or the whole of any other file. A `Lyre::State::Learned::Edit` names the text that it replaces, so an edit of a text that changed meanwhile is refused, and a refusal is a `Lyre::State::Learned::Refused`, not an error. The edits of a change are noted in `.unfinished` first, so after a crash the next access does the rest. `.known/` has a copy of each file as Lyre wrote it. A file that differs from its copy was edited by hand, which is kept and logged as a change of the owner. `Lyre::CLI::Learned` shows all of it, and passes every text through `Lyre::Printable`, because a terminal acts on control characters.
- **Memory.** `Lyre::Extensions::Memory` puts the memory files into the system prompt and offers the tool `remember`. The prompt block takes its text from the system message of the open episode when there is one (`Lyre::Extensions::StartedPrompt`), so the text stays the same until the next episode, also after a restart. `Lyre::Quote` checks in code that a quote stands in a saved message of the owner. An answer of the model doesn't count, because it can repeat what somebody planted in a tool's result. An extension that needs the chat gets a `Lyre::Extensions::Episode`, which `lyre ask` doesn't have, because it saves nothing.
- **Backup.** `Lyre::CLI::Backup` copies the state folder without stopping anybody, copies again what changed meanwhile while it holds the writes, and only then encrypts. `Lyre::Backup::Start` writes and reads the first line, which is not secret, and gives the output or input behind it: blocks that each prove their place in the file, so a changed, cut or rearranged file is refused. `Lyre::Backup::Archive` writes the files into it, each behind a line with its path and size. `LEFT_OUT` names what of the state folder a backup doesn't have. `Lyre::CLI::Restore` unpacks into a folder inside the empty state folder, because the state folder can be a mount that nothing can be renamed onto. `Lyre::State.fill` moves the content up when the whole file was read, and every command refuses a folder where that did not finish.
- **Note of the last episode.** `Lyre::Extensions::Note` puts the note of the episode before into the system prompt of a new one. `Lyre::Notes` finds it: it goes back over the episodes of the conversation that have none, for up to seven days. Like the memory block, it keeps the text that the episode started with, so a note that is finished later is for the next episode. Only the note of a `full` episode also comes later, because the chat goes on without a pause: the text of the block then changes, and riffer-rig tells the model so in a context update.
- **Review.** `Lyre::Review` is the background work that learns from a closed episode, and `Lyre::Review::Source` has one for each episode without a `Lyre::State::Review`. The model of the role `review` gets the episode from `Lyre::Review::Text`, which leaves out what a tool returned, because the results fill a small context and a planted text would come from there. It also leaves out the calls of `remember`: the memory files show what they saved, and a small model copies the quotes that were refused. It works on a `Lyre::Review::Draft`, which takes the changes in place of `Lyre::State::Learned`, and they are saved as one change after its last answer. A change that was saved before a crash is found by its source `review` and its episode, and isn't made again. An episode that doesn't fit the model is read in halves, each with the note and the changes of the parts before. The instructions are in `lib/lyre/review/instructions.md`. `Lyre::State::News` has the lines about it until the owner's next message.
- **Recall.** `Lyre::Extensions::Recall` offers the tool `search_conversations`. `Lyre::Recall` searches the session files themselves, the newest first, without an index: `Lyre::Recall::Said` picks what the owner and the model said, and `Lyre::Recall::Fold` drops case and accents.
- **State formats.** `Lyre::State::Upgrade` checks the number of the folder's formats. A change to a saved format adds one migration to the end of `Lyre::State::MIGRATIONS`, which raises that number by one. It is a hash from the files it changes, such as `runtime/sessions/*.jsonl`, to a pure function from the lines of such a file to its new ones.
- **Profile.** `Lyre::Profile` is the only code that knows where a profile's files are. Other code gets it, or the one path it needs.
- **Secrets.** `Lyre::Config.load` fills in the variables that `_FILE` variables name files for, and `Lyre::Config#env` is the environment with them. Code that needs a secret reads that one, and a setting that names a variable adds it to `Lyre::Config.referenced_variables`.
- **Time.** `Lyre::TimeZone` sets the zone of the process while an agent is open. `Lyre::TimeStamp` puts the time of a message of the owner in front of the text for the model, and `said` keeps their own words.
- **Reminders.** `Lyre::Reminders` keeps what the owner planned in the chat in `learned/jobs.yml`, one item of a YAML list each, whose id is a digest of its text. `Lyre::Reminders::Tool` is what the model gets. `Draft` makes a reminder of its arguments or says what is wrong, `Moment` does the arithmetic with local times, `Format` writes and reads an item, and `Words` says it to the owner. `Lyre::Daemon::Reminders` reads them on the thread of `Lyre::Daemon::Jobs`, every few seconds, because the file can change by hand or by an undo. It says fixed words through the router, without the model, and hands the prompts that repeat to the quiet jobs. A single one is removed only after the journal has it, so a crash can't lose it.
- **Schedule.** `Lyre::Schedule` reads and checks `schedule.yml` and says when a job runs next and whether it is due. `Lyre::Schedule::Timetable` does so for several jobs with their last runs, and `Lyre::Schedule::Request` words what the model is asked. Fugit only computes the time of a cron line.
- **Problems.** What the owner has to fix ends the start as one `Lyre::Invalid` with a list of `problems`. Only the functions that a command calls raise it. The ones below return their problems in a list next to the result, never in its place.
- **Image.** `Dockerfile` builds Ruby, the gems and the program in `sidecar/` in stages of their own and copies the results into one without compilers. Its Rust image has the version in `sidecar/rust-toolchain.toml`. `.dockerignore` lists the files that go in, so a new top-level file that Lyre needs at run time is added there. `compose.yaml` is the example for users. `bin/image` runs it with the profile in `test/image/`.
- **Tests.** Minitest with the spec DSL (`describe` / `it`, `assert_*`). `test/lyre/` mirrors `lib/lyre/`, shared fakes and helpers live in `test/support/`, fixtures in `test/fixtures/<topic>/`, `test/end_to_end_test.rb` runs `lyre serve` as a program against a fake homeserver, model and MCP servers, `test/unasked_texts_test.rb` sends what no message asked for, across restarts, and `test/rakelib/` covers the Rakefile's helpers in `rakelib/`. A whole run fails below 100% branch coverage of `lib/`.
- **Rust tests.** `sidecar/tests/` drives the program's parts against the fake homeserver of the Matrix SDK, with real encryption between two accounts.
- **Signatures.** `sig/` mirrors `lib/`, as in [Ruby typing](#ruby-typing). Other gems' signatures come from `rbs collection` (`rbs_collection.yaml` plus the committed lockfile). `bin/setup` installs them, and `bin/typecheck` fails if the lockfile is stale. Bump the pinned collection revision deliberately, with `bundle exec rbs collection update`.
- **Formatting.** `bin/rubyfmt` downloads a pinned [rv](https://github.com/spinel-coop/rv) release into `.tools/`, checks its checksum, and runs the rubyfmt inside it. RuboCop checks everything except layout.

## Inheritance policy

Contracts are RBS interfaces in `sig/`, never abstract base classes. Lyre defines no class for another class to inherit from: share code through a mixin or a collaborator. The only superclasses allowed, in `lib/` and tests alike, are `StandardError` subclasses and parents a framework mandates, which `.rubocop.yml` lists under `Bottrall/NoInheritance` as they come up.

## Pull requests

PR titles are [Conventional Commits](https://www.conventionalcommits.org/) (`feat: add X`, `fix: handle Y`), because each becomes the squash commit on `main`. CI checks the title. Fill in the PR template: the problem, the solution, and the proof that it works.

## Code style

- Prefer functional style: enumerable / array methods (`map`, `filter`, etc.) over manual loops for building a value.
- Favor immutability: return new values rather than mutating arguments.
- Write pure functions where possible; isolate side effects (I/O, DB, network) behind clear boundaries.
- Use a class only when an instance has identity, lifecycle, or mutable state. Otherwise use a module of pure functions.
- Don't use thrown exceptions for control flow: return an explicit result type, or follow the pattern this repo already uses. Reserve `throw` / `raise` for truly exceptional circumstances: programmer errors, unrecoverable state, framework-level boundaries.
- Fit the code to the rule. When a lint rule or type check fails, restructure the code until it passes. A config exemption is only for code the rule is genuinely wrong about: keep it narrow and rare, and put a comment beside it saying why.
- Ruby idioms: use `partition` rather than `any?` plus `reject`. Inline a single-use constant unless its name explains something. Extract a `let` once it has two users.

### Dependency injection

Don't construct or reach for collaborators inside a function or class: accept them as constructor or function parameters, typed as the **smallest interface** that captures what the function actually uses (`Emailer` with a `send` method, not `SendgridEmailService` with its 40-method API). Wire concrete implementations at the **application edge**: `main`, the entry point, a composition root. Take the field you read, not the record that holds it.

**Smell:** a long parameter list is a sign the unit does too much. Treat it as a question, not a limit: when you add a parameter to a list that's already long, or meet one, work out why it grew. Usually some parameters are only passed through to another call, different parts of the body use different groups of them, or callers always pass some together. Fix the cause: split the unit by responsibility, pass the collaborator that owns the passed-through values, or, if callers already treat a group as one thing, name it as a real concept. Never hide the count in a hash, a `Data` bag or `**options` that exists only to carry the parameters.

## Testing

- Test only our own code, never a third party's: not how a library, framework or tool behaves, nor that our config turns one of its features on.
- Only test what can change. Static code (generated files, constants, trivial accessors) gets at most a smoke test. Generated code is pinned at its generator: test the generator, not each generated output.
- A test that pins a why is a last resort, for when a better name and a better design can't make the code obvious. It's for a fact outside the code that a change could break unseen, such as a caller that relies on the behaviour, and its name states that fact ("keeps in-flight handlers running after the input ends, because embedders rely on it"). Every other test name states the behaviour only.
- A test file tests only the concerns of the unit it's mapped to. If testing X requires driving Y's entry point, either the behaviour belongs in X's own file with collaborators injected, or Y's file is covering for a missing X test. A behaviour belongs to the unit whose contract it is, even when observing it means calling through an object that unit returns. A composer's tests assert the composer's outcomes only, never a collaborator's branches, which are pinned in the collaborator's own file.
- Inside a `describe`, refusals and early returns come first, in the order the code checks them, then the main path, then whole-result tests. Put a new test where its branch sits, not at the end. In Ruby, `bin/ci` prints the order a `describe`'s tests should follow when they differ.
- A branch no input can reach is dead: delete it rather than contrive a test for it.
- A test must fail when you delete the branch it covers: build the input so every earlier guard passes, and give each operand of `a && b` a test where it alone decides.
- When you move behaviour into a new unit, move its tests in the same commit; the old caller keeps one test showing it's wired up.
- In Ruby, to check an error's message, use `assert_raises_with_message`.
- To replace a collaborator in a test, pass the unit a fake through the parameters it already takes its collaborators by.

## Ruby typing

- Types live only in `sig/`, one file per `lib/` file: `lib/lyre/some/thing.rb` is typed by `sig/lyre/some/thing.rbs`. Change both in the same commit.
- Write no `#:`, `#[...]` or `# @rbs` comment in `lib/`. rubyfmt moves a trailing comment to the line above, where it no longer types anything, and inside a multi-line expression that can change what the code does.
- Declare every constant, instance variable, `attr_reader` and method. Steep takes the type of an empty collection from the declaration of the constant or instance variable it is assigned to, or from the method that returns it.
- An empty collection with none of those (a frozen constant, `{}.freeze`, or the seed of an `each_with_object`) starts as a local typed by Steep's `# @type var name: Type`, on its own line above the assignment. rubyfmt leaves that form in place.
- Never write `untyped` where a type can be named: Steep accepts it silently, and nothing else flags it.
- A `Data.define` record is a `class Name < Data` with one `attr_reader` per member and a `def self.new` that takes every member as a keyword. Steep can't compare the two, so `bin/typecheck` does.
- Never use `Struct`, or give a `Data` record a block, a mixin or a reopened body: Steep can't see what those add. Use a plain class instead, frozen when nothing changes, with typed readers and a typed `initialize`.
- A plain class declares its readers with `attr_reader` and a `# @dynamic` comment listing them on the line directly above: without it Steep can't see `attr_reader` as a method implementation (https://github.com/soutaro/steep/issues/1036), and RuboCop's Style/TrivialAccessors prefers `attr_reader` over `def` readers anyway. riffer-rig uses the same pattern. The readers' types still live in `sig/`.
- Never pass fixed-key hashes between methods; an RBS record type such as `{ url: String }` is the tell. Parsed JSON and settings stay `Hash` until the boundary turns them into objects.
- Declare an interface only when different objects satisfy it (two or more implementers, or a contract a consumer implements) or when a boundary forbids naming the one class. When only one class is ever passed, name that class; a test fake is not a second implementer. In Ruby, the "smallest interface" from Code style is the concrete class until this two-implementer test passes.
- `sig/_private/` holds stubs for gaps in stdlib and third-party signatures that only method bodies use, one file per gem or library (`open3.rbs`). Check the gem's own RBS and gem_rbs_collection before writing one, and delete the stub once real signatures exist. RBS skips `_`-prefixed directories in library mode, so a type that a signature outside `sig/_private/` names is declared beside that signature instead.

## Comments and documentation

Code should be obvious on its own. When it isn't, fix the code: first a better name, so it says what a thing is or does; then a better design, because code that needs explaining is often a design smell, such as a fact kept in two places, a hidden dependency, or a function doing two things. Only when neither can carry it is a why pinned in a test (see Testing).

The one comment allowed in code documents a workaround for an actual issue in a third party we don't control: a bug, limitation or quirk in a library, API, browser or tool. No name or design of ours can carry that why. Say why the workaround is needed and link the URL of the issue, or of the page that documents the behaviour, never a homepage or general docs. Delete the comment with the workaround once the issue is fixed.

## Making a change

Judgement calls no check can decide. Read them before you write and again before you hand back.

- Before adding a constant, regex, formula or helper, search for one that already exists and reuse it. Before writing a loop or helper over a core type or a gem's objects, check for a built-in that does the job.
- Write only what this change uses: no hook, option or config entry for something that doesn't exist yet.
- When you branch on a value a library defines (an RBS type, a parser node), handle every variant, or send it to the documented "unsupported" result.
- Rescue only the failures you expect, by naming their classes; anything else propagates. Never `rescue StandardError` or a bare `rescue` to keep a contract.
- Don't add a fallback (`|| {}`, `&.`, a default) for a case no real input reaches; use `fetch` so a broken assumption fails loudly.
- Docs describe the code as it is: when behaviour changes, make every sentence about it in the README match. What changed goes in the PR title and body, never in the README or a comment.
- When a review finds a bug, fix its class: search for the same shape and test each instance.
- A follow-up you mention in a PR body is an issue you file before merging.
