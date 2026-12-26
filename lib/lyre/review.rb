# frozen_string_literal: true

class Lyre::Review
  class Unfinished < StandardError
  end

  class Outdated < StandardError
  end

  SOURCE = "review"
  LEAST_MESSAGES = 2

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

    edits = saved_edits || review(Text.of(messages))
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
    @conversations.mark_reviewed(@episode, outcome, remembered.map { |edit| Lyre::Memory::Tool.line(edit) })
  end

  def saved_edits
    @learned.changes.find { |change| change.source == SOURCE && change.episode == id }&.edits
  end

  def review(text)
    draft = Draft.new(@learned, id)
    parts = [text]
    while (part = parts.shift)
      trial = draft.dup
      stop_reason = ask(part, trial)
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

    save(draft.edits)
  end

  def save(edits)
    return edits if edits.empty?

    saved = @learned.change(edits, source: SOURCE, episode: id, max_chars: nil)
    raise Outdated, saved.reason if saved.is_a?(Lyre::State::Learned::Refused)

    saved.edits
  end

  def ask(part, draft)
    offered = Lyre::Extensions::Episode.new(
      id:,
      sessions: @sessions,
      learned: draft,
      note: -> (_started) { },
      source: -> { SOURCE },
      clock: @clock,
      tell: -> (_line) { }
    )
    runtime = @agent.build_review(offered, Extension.call(draft))
    begin
      @runtime = runtime
      runtime.on_message { runtime.cancel if @cancelled }
      Lyre::FullContext.or_stop_reason { stop_reason_of(runtime, part) }
    ensure
      @runtime = nil
      runtime.close
    end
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
