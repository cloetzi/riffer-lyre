# frozen_string_literal: true

require "json"
require "time"

class Lyre::State::Approvals
  Answered = Data.define(:answer, :at, :allowed_in_a_row, :hinted)

  FILE = "runtime/approvals.json"
  HINT_AFTER = 5

  def initialize(path, writes)
    @path = path
    @writes = writes
    @mutex = Mutex.new
  end

  def note(server, tool, answer, now)
    change(server, tool) do |before|
      allowed_in_a_row = answer == :allowed ? (before&.allowed_in_a_row || 0) + 1 : 0
      hinted = answer != :refused && before&.hinted == true
      Answered.new(answer: answer.to_s, at: now.getutc.iso8601(6), allowed_in_a_row:, hinted:)
    end
  end

  def hint_due?(server, tool)
    due = false
    change(server, tool) do |before|
      next before unless before && !before.hinted && before.allowed_in_a_row >= HINT_AFTER

      due = true
      before.with(hinted: true)
    end

    due
  end

  private

  def change(server, tool)
    @mutex.synchronize do
      @writes.share do
        servers = read
        tools = servers[server]
        before = tools && tools[tool]
        after = yield(before)
        save({**servers, server => {**tools, tool => after}}) if after && after != before
      end
    end
  end

  def read
    return {} unless File.exist?(@path)

    JSON.parse(File.read(@path, encoding: Encoding::UTF_8)).transform_values do |tools|
      tools.transform_values do |saved|
        Answered.new(
          answer: saved.fetch("answer"),
          at: saved.fetch("at"),
          allowed_in_a_row: saved.fetch("allowed_in_a_row"),
          hinted: saved.fetch("hinted")
        )
      end
    end
  end

  def save(servers)
    saved = servers.transform_values { |tools| tools.transform_values(&:to_h) }
    Lyre::State::Folder.replace_file(@path, JSON.pretty_generate(saved))
  end
end
