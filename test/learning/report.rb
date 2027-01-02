# frozen_string_literal: true

module Learning::Report
  extend self

  Run = Data.define(:conversation, :failures, :broken, :seconds)

  SHOWN = 160

  def run_line(run)
    failed = run.failures.map { |check, found| "  - not: #{check} (#{shorten(found)})" }
    broken = "  - #{run.broken}" if run.broken
    outcome = passed?(run) ? "passed" : "failed"
    title = "#{run.broken ? "broken" : outcome}  #{run.conversation.name}, #{run.seconds.round} s"
    [title, broken, *failed].compact.join("\n")
  end

  def transcript(result, read)
    said = result.exchanges.flat_map { |exchange| lines(exchange) }
    texts = read.map { |place| "#{place}:\n#{result.text(place)}" }
    (said + result.noted + texts).join("\n")
  end

  def table(runs)
    rows = runs.reject(&:broken).group_by(&:conversation).flat_map do |conversation, same|
      checks = conversation.checks.keys.map do |check|
        row("", check, same.count { |run| !run.failures.key?(check) }, same)
      end

      [row(conversation.name, "**all of it**", same.count { |run| passed?(run) }, same), *checks]
    end

    ["| Conversation | Check | Passed |", "| --- | --- | --- |", *rows].join("\n")
  end

  private

  def passed?(run) = run.broken.nil? && run.failures.empty?

  def row(name, check, passed, runs) = "| #{name} | #{check} | #{passed} of #{runs.size} |"

  def lines(exchange)
    calls = exchange.calls.map { |call| "  [#{call}]" }
    told = exchange.told.map { |line| "  * #{line}" }
    ["> #{exchange.said}", *calls, exchange.answer, *told, ""]
  end

  def shorten(text)
    line = text.gsub(/\s+/, " ").strip
    line = "nothing" if line.empty?
    line.length > SHOWN ? "#{line[0, SHOWN]}…" : line
  end
end
