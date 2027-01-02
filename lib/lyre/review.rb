# frozen_string_literal: true

class Lyre::Review
  class Unfinished < StandardError
  end

  class Outdated < StandardError
  end

  SOURCE = "review"
  LEAST_MESSAGES = 2
  LEARNED = "Learned how to do \"%s\". See or undo it with lyre learned."

  def self.enough?(messages)
    messages.count { |message| message.fetch(:source) == "owner" } >= LEAST_MESSAGES
  end

  def initialize(episode, conversations:, sessions:, learned:, agent:, clock:)
    @episode = episode
    @conversations = conversations
    @sessions = sessions
    @learned = learned
    @agent = agent
    @clock = clock
    @cancelled = false
  end

  def id = @episode.id

  def run
    messages = Text.messages(@sessions.read(id))
    return finish("skipped", []) unless self.class.enough?(messages)

    edits = saved_edits || review(messages)
    finish("done", edits) if edits
  end

  def cancel
    @cancelled = true
    @runtime&.cancel
  end

  def give_up = finish("failed", [])

  private

  def finish(outcome, edits)
    remembered = edits.select { |edit| Lyre::State::Learned::MEMORY_FILES.include?(edit.file) }
    offers = @conversations.offers(@episode.conversation)
    skills_in(edits, Lyre::State::Learned::OFFER_FILE).each { |name| offers.add(id, Lyre::SkillOffers::KIND, name) }
    kept = skills_in(edits, Lyre::State::Learned::SKILL_FILE)
    lines = remembered.map { |edit| Lyre::Memory::Tool.line(edit) } + kept.map { |name| format(LEARNED, name) }
    @conversations.mark_reviewed(@episode, outcome, lines)
  end

  def skills_in(edits, pattern) = edits.filter_map { |edit| edit.file[pattern, 1] }

  def saved_edits
    earlier = earlier_edits
    earlier unless earlier.nil? || erased?(earlier)
  end

  def earlier_edits = @learned.changes.rfind { |change| change.source == SOURCE && change.episode == id }&.edits

  def erased?(edits)
    edits.any? { |edit| Lyre::State::Learned.episode_of(edit.file) && edit.after == Lyre::State::Redaction::DELETED }
  end

  def review(messages)
    draft = Draft.new(@learned, id)
    parts = [Text.of(messages)]
    learning = Text.tools_used?(messages) ? @agent.skill_learning : "off"
    while (part = parts.shift)
      trial = draft.dup
      stop_reason = ask(part, trial, learning)
      return if @cancelled

      case stop_reason
      when :completed
        draft = trial
      when :context_window
        parts = Text.halves(part) + parts
      else
        raise Unfinished, stop_reason.to_s
      end
    end

    edits = draft.edits
    save(earlier_edits ? edits.select { |edit| Lyre::State::Learned.episode_of(edit.file) } : edits)
  end

  def save(edits)
    return edits if edits.empty?

    saved = @learned.change(edits, source: SOURCE, episode: id, max_chars: nil)
    raise Outdated, saved.reason if saved.is_a?(Lyre::State::Learned::Refused)

    saved.edits
  end

  def ask(part, draft, learning)
    episode = offered(draft)
    runtime = @agent.build_review(episode, extensions(draft, episode, learning))
    begin
      @runtime = runtime
      runtime.on_message { runtime.cancel if @cancelled }
      Lyre::FullContext.or_stop_reason { stop_reason_of(runtime, part) }
    ensure
      @runtime = nil
      runtime.close
    end
  end

  def offered(draft)
    Lyre::Extensions::Episode.new(
      id:,
      sessions: @sessions,
      learned: draft,
      forgetting: nil,
      note: -> (_started) { },
      offers: nil,
      source: -> { SOURCE },
      clock: @clock,
      tell: -> (_line) { },
      ask: -> (_text, _yes) { },
      approve: Lyre::Mcp::AskingServer::NOBODY,
      show: -> (message) { message }
    )
  end

  def extensions(draft, episode, learning)
    return [Extension.call(draft)] if learning == "off"

    skill = SkillExtension.call(draft, episode, profile_skills: @agent.profile_skills, auto: learning == "auto")
    [Extension.call(draft), skill]
  end

  def stop_reason_of(runtime, part)
    # @type var stop_reason: Symbol?
    stop_reason = nil
    runtime.prompt(part) do |event|
      case event
      when Riffer::Rig::Events::TurnEnd
        stop_reason = event.stop_reason
      end
    end

    stop_reason
  end
end
