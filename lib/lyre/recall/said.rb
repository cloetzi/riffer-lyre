# frozen_string_literal: true

class Lyre::Recall::Said
  SOURCES = %w[owner model].freeze

  def self.in(entries)
    Lyre::State::Transcript.messages_in(Lyre::State::Transcript.standing(entries)).filter_map do |entry|
      saved = entry.message
      next if saved[:carried] || !SOURCES.include?(saved.fetch(:source))

      text = (saved[:said] || Riffer::Messages::Base.from_hash(saved).content).strip
      new(saved.fetch(:source), text, Time.new(entry.recorded_at.to_s).localtime) unless text.empty?
    end
  end

  # @dynamic source, text, time, folded
  attr_reader :source, :text, :time, :folded

  def initialize(source, text, time)
    @source = source
    @text = text
    @time = time
    @folded = Lyre::Recall::Fold.call(text)
    freeze
  end
end
