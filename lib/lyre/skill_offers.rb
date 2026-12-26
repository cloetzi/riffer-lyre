# frozen_string_literal: true

class Lyre::SkillOffers
  KIND = "skill"
  MAX_DAYS = 7
  SECONDS_PER_DAY = 86_400
  SOURCE = "offer"

  def initialize(learned, clock:)
    @learned = learned
    @clock = clock
    freeze
  end

  def question(name)
    skill, = Lyre::SkillText.parse(name, offered(name).to_s)
    return unless skill

    began = kept(name) ? "I worked out a better way for" : "I worked out how to do"
    "#{began} \"#{name}\": #{Lyre::OneLine.of(skill.description)}\nKeep it for next time? Answer \"yes\" to keep it."
  end

  def accept(offer)
    name = offer.name
    text = offered(name)
    return unless text
    return decline(offer) if @clock.call - Time.new(offer.recorded_at) > MAX_DAYS * SECONDS_PER_DAY

    made = change(edit(offer_file(name), text, nil), edit(skill_file(name), kept(name), text))
    return "I couldn't keep \"#{name}\": #{made.reason}." if made.is_a?(Lyre::State::Learned::Refused)

    "Kept. I'll use \"#{name}\" from our next conversation on."
  end

  def decline(offer)
    name = offer.name
    text = offered(name)
    change(edit(offer_file(name), text, nil)) if text
    nil
  end

  private

  def offer_file(name) = Lyre::State::Learned.offer(name)

  def skill_file(name) = Lyre::State::Learned.skill(name)

  def offered(name) = @learned.entries(offer_file(name)).first

  def kept(name) = @learned.entries(skill_file(name)).first

  def edit(file, before, after) = Lyre::State::Learned::Edit.new(file:, before:, after:)

  def change(*edits) = @learned.change(edits, source: SOURCE, episode: nil, max_chars: nil)
end
