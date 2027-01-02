# frozen_string_literal: true

require "securerandom"

class Lyre::Conversation
  TOO_LONG = "The conversation got too long for the model. It goes on with only its last messages."
  STILL_TOO_LONG = "That is still too long for the model. The next message starts without the earlier ones."
  BROKEN_OFF = "The answer to this message broke off: \"%s\"\n" \
    "What was already done for it is above. Go on from there and answer it."

  PHOTO_REFUSED = "My model could not take a picture in this chat, so it goes on without it."

  # @dynamic question
  attr_reader :question

  def initialize(
    agent:,
    episodes:,
    learned:,
    forgetting:,
    news:,
    offers:,
    approvals:,
    photos:,
    clock:,
    run_ruby: nil,
    read_file: nil,
    on_turn: -> (_messages, _stop_reason, _seconds, _approvals) { }
  )
    @agent = agent
    @episodes = episodes
    @learned = learned
    @forgetting = forgetting
    @news = news
    @saved_offers = offers
    @saved_approvals = approvals
    @photos = photos
    @read_file = read_file
    @clock = clock
    @question = Lyre::OpenQuestion.new
    @offers = Lyre::Offers.new(offers, kinds, question)
    @offers.reopen
    @run_ruby = run_ruby
    @on_turn = on_turn
    @messages = []
    @definitions = {}
    @told = []
    @down = []
    @joins = [Lyre::Joining.extension { |messages| join(messages) }]
  end

  def id = @episodes.conversation

  def turn(
    prompts,
    output,
    stopped:,
    again: false,
    joining: -> { [] },
    unanswerable: -> { :unattended },
    wrote: -> { false }
  )
    @stopped = stopped
    @joining = joining
    @output = noted(output)
    @approvals = Lyre::Approvals.new(@saved_approvals, question, @output, clock: @clock, unanswerable:, wrote:)
    reported do
      earlier = question.current
      end_episode
      stop_reason = answer(again ? repeated(prompts) : prompts, @output)
      @approvals.hint_how_to_stop_asking
      question.drop if earlier && asked? && earlier.equal?(question.current)
      end_full_episode
      stop_reason
    end
  end

  def make_offer(output)
    @offers.make(noted(output)) unless asked? || question.open?
  end

  def note(line) = @episodes.note(line)

  def say(text, job:)
    end_episode
    start_episode(@agent.mcp).close unless @episodes.open?
    close
    @episodes.say(text, job:)
  end

  def cancel
    @runtime&.cancel
  end

  def open? = !@runtime.nil?

  def close
    @runtime&.close
    @runtime = nil
  end

  private

  def kinds
    skills = Lyre::SkillOffers.new(@learned, clock: @clock) if @agent.skill_learning != "off"
    check_ins = Lyre::Reminders::Offers.new(Lyre::Reminders.new(@learned), clock: @clock) if @agent.check_in_offers?
    {Lyre::SkillOffers::KIND => skills, Lyre::Reminders::Offers::KIND => check_ins}.compact
  end

  def noted(output) = NotedOutput.new(output) { |line| note(line) }

  def asked?
    last = @messages.last
    last.is_a?(Riffer::Messages::Assistant) && last.content.rstrip.end_with?("?")
  end

  def reported
    @messages = []
    @refusal_told = false
    began = @clock.call
    # @type var stop_reason: Symbol?
    stop_reason = :failed
    begin
      stop_reason = yield
    ensure
      @on_turn.call(@messages, stop_reason, @clock.call - began, @approvals.answers)
    end
  end

  def answer(prompts, output)
    stop_reason = attempt(prompts, output)
    return stop_reason unless stop_reason == :context_window

    entries = @episodes.entries
    tools_ran = @messages.any?(Riffer::Messages::Tool)
    close_episode("full", tools_ran ? entries : Lyre::History.before_last_turn(entries, messages: @messages.size))
    output.notice(TOO_LONG)
    tools_ran ? stop_reason : repeat(output)
  end

  def end_episode
    reason = @episodes.over
    @episodes.close(reason) if reason
    close unless @episodes.open?
  end

  def end_full_episode
    runtime = @runtime
    return unless runtime && @episodes.full?(Lyre::ContextSize.tokens(runtime.agent.session.messages))

    close_episode("full") if Lyre::Review.enough?(Lyre::Review::Text.messages(@episodes.entries))
  end

  def close_episode(reason, carry = nil)
    close
    @episodes.close(reason, carry:)
  end

  def repeated(prompts)
    refs = prompts.filter_map(&:ref)
    entries = @episodes.entries
    turn = Lyre::History.turn_of(entries, refs)
    asked = turn.filter_map { |entry| entry.message[:ref] }
    if !@episodes.open?
      @episodes.carry(entries - turn)
    elsif turn.size > asked.size
      text = format(BROKEN_OFF, prompts.map(&:text).join("\n"))
      return [Lyre::Prompt.new(text:, source: "lyre", ref: nil, said: nil, attachments: [])]
    elsif asked.any?
      close
      @messages = []
      asked.each { |ref| @episodes.withdraw(ref) }
    end

    prompts
  end

  def attempt(prompts, output)
    ask_model(prompts, output)
  rescue Riffer::Error => e
    raise unless Lyre::RefusedPhoto.reported_by?(e)

    refused = @episodes.unproven_photos
    raise if refused.empty?

    close
    @episodes.leave_out(refused)
    tell_refusal
    ask_model(repeated(@prompts), output)
  end

  def tell_refusal
    @output.notice(PHOTO_REFUSED) unless @refusal_told
    @refusal_told = true
  end

  def without_refused(prompt)
    sent = prompt.attachments
    return prompt if sent.empty?

    left_out = @episodes.left_out
    attachments = sent.map do |attachment|
      left_out.include?(attachment.sha256) ? attachment.with(sha256: nil) : attachment
    end

    return prompt if attachments == sent

    tell_refusal
    prompt.with(attachments:)
  end

  def ask_model(prompts, output)
    prompts = prompts.map { |prompt| without_refused(prompt) }
    @prompts = prompts.first(1)
    @rest = prompts.drop(1)
    @unshown = @prompts.fetch(0)
    @agent.read_tools_again unless @episodes.open? && @episodes.id == @tools_read
    mcp = @agent.mcp
    runtime = runtime_with(mcp)
    @tools_read = @episodes.id
    tell_missing(mcp, output)
    @news.tell { |line| output.notice(line) } if @prompts.fetch(0).source == "owner"
    stop_reason = Lyre::FullContext.or_stop_reason do
      Lyre::Turn.call(runtime, @prompts.fetch(0).text, output)
    end

    return stop_reason unless %i[guardrail_blocked interrupted].include?(stop_reason)

    close
    :cancelled
  end

  def join(messages)
    prompts = @rest + @joining.call.map { |prompt| without_refused(prompt) }
    @rest = []
    @approvals.owner_wrote if prompts.any?
    @prompts += prompts
    joined = prompts.map do |prompt|
      message = Riffer::Messages::User.new(prompt.text)
      keep(message, prompt)
      @photos.add(message, prompt.attachments)
    end

    @photos.limit(show_photos(messages) + joined) unless @stopped.call
  end

  def show_photos(messages)
    unshown = @unshown
    @unshown = nil
    return messages unless unshown

    asked = messages.rindex { |message| message.is_a?(Riffer::Messages::User) && message.content == unshown.text }
    messages.map.with_index { |message, index| index == asked ? @photos.add(message, unshown.attachments) : message }
  end

  def keep(message, prompt)
    @episodes.save(message, prompt)
    @messages << message
  end

  def keep_images(message)
    kept = @photos.keep(id, message.files)
    left_out = @episodes.left_out
    shown = kept.map { |image| left_out.include?(image[:sha256]) ? not_kept(image) : image }
    @episodes.save_images(message, shown)
    @messages << message
    return message if shown == kept

    saved = {role: "user", content: message.content, id: message.id, source: "tool", attachments: shown}
    @photos.add_saved([saved]).map { |with_files| Riffer::Messages::User.from_hash(with_files) }.fetch(0)
  end

  def not_kept(image) = {kind: image[:kind], media_type: image[:media_type], sha256: nil}

  def repeat(output)
    stop_reason = attempt(@prompts, output)
    if stop_reason == :context_window
      output.notice(STILL_TOO_LONG)
      close_episode("full", [])
    end

    stop_reason
  end

  def runtime_with(mcp)
    runtime = @runtime
    if runtime.nil?
      runtime = build_runtime(mcp)
    elsif mcp.definitions != @definitions
      @agent.rebuild_runtime(runtime, mcp:, episode: offered(runtime.id), also: @joins)
    end

    @definitions = mcp.definitions
    @runtime = runtime
  end

  def tell_missing(mcp, output)
    down = mcp.down.keys
    problems = mcp.down.values + mcp.left_out
    back = (@down - down).map { |name| "MCP server \"#{name}\" is connected now, so its tools are back." }
    (back + (problems - @told)).each { |line| output.notice(line) }
    @told = problems
    @down = down
  end

  def build_runtime(mcp)
    runtime = @episodes.open? ? runtime_from(@episodes.id, @episodes.entries, mcp) : start_episode(mcp)
    runtime.on_message do |message|
      keep(message, @prompts.fetch(0))
      runtime.cancel if @stopped.call
    end

    runtime
  end

  def start_episode(mcp)
    carried = @episodes.carried
    runtime = runtime_from(SecureRandom.uuid_v7, carried, mcp)
    @episodes.start(runtime, carried)
    runtime
  end

  def runtime_from(episode, entries, mcp)
    snapshot = Lyre::State::Transcript.snapshot(episode, entries)
    @agent.build_runtime(
      host: Riffer::Rig::Hosts::Null.new,
      mcp:,
      episode: offered(episode.to_s),
      also: @joins,
      snapshot: {**snapshot, messages: @photos.add_saved(snapshot.fetch(:messages))}
    )
  end

  def offered(id)
    source = -> { @prompts.fetch(-1).source }
    Lyre::Extensions::Episode.new(
      id:,
      sessions: @episodes.sessions,
      learned: @learned,
      source:,
      clock: @clock,
      run_ruby: @run_ruby,
      chat:
    )
  end

  def chat
    Lyre::Extensions::Chat.new(
      conversation: id,
      sending:,
      forgetting: @forgetting,
      note: -> (started) { note_for(started) },
      offers: @saved_offers,
      tell: -> (line) { @output.notice(line) },
      ask: -> (text, yes) { ask_owner(text, yes) },
      approve: -> (text, tool, seconds) { @approvals.ask(text, tool, seconds) },
      show: -> (message) { keep_images(message) }
    )
  end

  def sending
    read = @read_file
    return unless read

    deliver = -> (bytes, filename, caption) { @output.file(bytes, filename, caption) }
    Lyre::Extensions::Sending.new(read:, deliver:)
  end

  def ask_owner(text, yes)
    nothing = -> { }
    question.ask(text, Lyre::OpenQuestion::Answers.new(yes:, no: nothing, dropped: nothing), @output)
  end

  def note_for(started)
    sessions = @episodes.sessions
    Lyre::Notes.current(started, previous: @episodes.previous, sessions:, learned: @learned, now: @clock.call)
  end
end
