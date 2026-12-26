# frozen_string_literal: true

class Lyre::Forgetting
  SHORTEST = 3
  DAY = "%-d %B %Y"
  OUT_OF_REACH = "I can't reach backups made earlier, the messages in the chat app itself, " \
    "or what the provider of a model keeps."

  Question = Data.define(:text)
  Refused = Data.define(:reason)
  Proposal = Data.define(:found, :things)

  def initialize(eraser, conversations)
    @eraser = eraser
    @conversations = conversations
    @confirmed = false
  end

  def asked? = !@proposal.nil?

  def drop
    @proposal = nil unless @confirmed
  end

  def propose(quotes)
    if quotes.empty? || quotes.any? { |quote| Lyre::Quote.plain(quote).length < SHORTEST }
      return Refused.new(reason: "each of the words must have at least #{SHORTEST} letters or digits")
    end

    found = @eraser.find(quotes)
    things = things_in(found)
    return Refused.new(reason: "no message and nothing you noted has them") if things.empty?

    @proposal = Proposal.new(found:, things:)
    @confirmed = false
    words = quotes.map { |quote| "\"#{quote}\"" }.join(" or ")
    Question.new(
      text: "Should I delete everything with #{words}? That is #{[things, *days_of(found.days)].join(", ")}. " \
        "This can't be undone. Answer \"yes\" to delete."
    )
  end

  def answer(prompt, again:)
    owner = prompt.source == "owner"
    drop if again || !owner
    proposal = @proposal
    return unless proposal && owner

    if (prompt.said || prompt.text).match?(Lyre::Offers::YES)
      @confirmed = true
      @conversations.erased(@eraser.erase(proposal.found))
      line = "Deleted #{proposal.things}. #{OUT_OF_REACH}"
    end

    @proposal = nil
    line
  end

  private

  def things_in(found)
    counts = {
      "message" => found.messages,
      "noted fact" => found.facts,
      "note" => found.notes,
      "learned skill" => found.skills,
      "reminder" => found.reminders,
      "offered check-in" => found.offers
    }
    things = counts.filter_map { |thing, count| "#{count} #{thing}#{"s" if count > 1}" if count.positive? }
    [things[...-1].to_a.join(", "), *things.last].reject(&:empty?).join(" and ")
  end

  def days_of(days)
    return if days.empty?

    first, last = days.minmax.compact.map { |day| day.strftime(DAY) }
    return "from #{first}" if days.size == 1

    days.size == 2 ? "from #{first} and #{last}" : "from #{days.size} days between #{first} and #{last}"
  end
end
