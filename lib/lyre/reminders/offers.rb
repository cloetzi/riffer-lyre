# frozen_string_literal: true

class Lyre::Reminders::Offers
  KIND = "reminder"
  SOURCE = "offer"
  MORNING = 6

  def initialize(reminders, clock:)
    @reminders = reminders
    @clock = clock
    freeze
  end

  def problem(reminder, added, episode:)
    night = at_night(reminder.at&.getlocal)
    return night if night

    here = added.select { |offer| offer.episode == episode }.filter_map { |offer| load(offer.name) }
    return "the owner has a reminder or an offer for that already" if known?(reminder, here)

    today = @clock.call.getlocal.to_date
    return unless added.any? { |offer| Time.new(offer.recorded_at).getlocal.to_date == today }

    "something was offered today already, and Lyre offers at most one thing a day"
  end

  def question(name)
    now = @clock.call
    reminder = upcoming(name, now)
    return unless reminder

    "Shall I check in with you then? Answer \"yes\" and I will.\n#{Lyre::Reminders::Words.line(reminder, now)}"
  end

  def accept(offer)
    now = @clock.call
    reminder = upcoming(offer.name, now)
    return unless reminder
    return "I couldn't set that: there are #{Lyre::Reminders::MOST} reminders already." if @reminders.full?

    made = @reminders.add(reminder, source: SOURCE, episode: offer.episode)
    return "I couldn't set that: #{made.reason}." if made.is_a?(Lyre::State::Learned::Refused)

    "I will. #{Lyre::Reminders::Words.line(reminder, now)}"
  end

  def decline(_offer) = nil

  private

  def at_night(at)
    return unless at && at.hour < MORNING

    "#{at.strftime("%R")} is at night. \"At two\" in the afternoon is 14:00. Call this tool again with the time " \
      "on the 24-hour clock, some hours after the event"
  end

  def known?(reminder, offered)
    about = Lyre::Quote.plain(reminder.about.to_s)
    (offered + @reminders.all.map(&:reminder)).any? do |other|
      [other.at, other.cron] == [reminder.at, reminder.cron] || Lyre::Quote.plain(other.about.to_s) == about
    end
  end

  def upcoming(name, now)
    reminder = load(name)
    at = reminder&.at
    reminder unless at && at <= now
  end

  def load(name) = Lyre::Reminders::Format.load(name)
end
