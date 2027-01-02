# frozen_string_literal: true

class Lyre::Forgetting
  SHORTEST = 3
  DAY = "%-d %B %Y"
  OUT_OF_REACH = "I can't reach backups made earlier, the messages in the chat app itself, " \
    "or what the provider of a model keeps."

  RUBY_RESET = "The variables and files of Ruby code are gone too, in every chat."
  RUBY_LATER = "The sandbox can't be reached now, so the variables and files of Ruby code are still there. " \
    "I delete them as soon as it is back."

  Refused = Data.define(:reason)
  Proposal = Data.define(:text, :found, :things)

  def initialize(eraser, conversations, workspaces)
    @eraser = eraser
    @conversations = conversations
    @workspaces = workspaces
    freeze
  end

  def propose(quotes)
    if quotes.empty? || quotes.any? { |quote| Lyre::Quote.plain(quote).length < SHORTEST }
      return Refused.new(reason: "each of the words must have at least #{SHORTEST} letters or digits")
    end

    found = @eraser.find(quotes)
    things = things_in(found)
    return Refused.new(reason: "no message and nothing you noted has them") if things.empty?

    words = quotes.map { |quote| "\"#{quote}\"" }.join(" or ")
    Proposal.new(
      text: "Should I delete everything with #{words}? That is #{[things, *days_of(found.days)].join(", ")}. " \
        "This can't be undone. Answer \"yes\" to delete.",
      found:,
      things:
    )
  end

  def delete(proposal)
    @conversations.erased(@eraser.erase(proposal.found))
    ["Deleted #{proposal.things}.", reset_workspaces, OUT_OF_REACH].compact.join(" ")
  end

  private

  def reset_workspaces
    workspaces = @workspaces
    return workspaces.reset_all? { false } ? RUBY_RESET : RUBY_LATER if workspaces

    @eraser.workspaces_erased
    nil
  end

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
