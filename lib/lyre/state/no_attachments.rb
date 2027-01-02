# frozen_string_literal: true

module Lyre::State::NoAttachments
  extend self

  def add(lines) = lines.map { |line| add_to(line) }

  private

  def add_to(line)
    case line.fetch(:type)
    when "received"
      without(line)
    when "run", "joined"
      {**line, prompt: without(line.fetch(:prompt))}
    when "started"
      {**line, prompts: line.fetch(:prompts).map { |prompt| without(prompt) }}
    else
      line
    end
  end

  def without(saved) = {**saved, attachments: []}
end
