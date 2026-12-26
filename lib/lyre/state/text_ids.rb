# frozen_string_literal: true

module Lyre::State::TextIds
  extend self

  def add(lines)
    rooms = lines
      .filter_map { |line| line.values_at(:id, :room) if line.fetch(:type) == "received" }
      .to_h
    counts = Hash.new(0)
    lines.map do |line|
      next line unless line.fetch(:type) == "text"

      cause = line.fetch(:id)
      number = counts[cause]
      counts[cause] += 1
      {**line, id: "#{cause}-#{number}", cause:, room: rooms.fetch(cause)}
    end
  end
end
