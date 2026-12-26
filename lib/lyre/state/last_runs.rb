# frozen_string_literal: true

require "json"
require "time"

class Lyre::State::LastRuns
  Told = Data.define(:text, :at)
  Run = Data.define(:at, :told)

  FILE = "runtime/last-run.json"

  def initialize(path, writes)
    @path = path
    @writes = writes
    @mutex = Mutex.new
  end

  def watch(names, now)
    change { |runs| names.to_h { |name| [name, runs.fetch(name) { Run.new(at: now, told: nil) }] } }
  end

  def last_at(name) = read[name]&.at

  def last_told(name) = read[name]&.told

  def start(name, now) = change_run(name) { |run| run.with(at: now) }

  def tell(name, text, now) = change_run(name) { |run| run.with(told: Told.new(text:, at: now)) }

  def erase
    replace do |runs|
      runs.transform_values do |run|
        told = run.told
        told && yield(told.text) ? run.with(told: nil) : run
      end
    end
  end

  private

  def change_run(name)
    change do |runs|
      runs.key?(name) ? {**runs, name => yield(runs.fetch(name))} : runs
    end
  end

  def change(&) = @mutex.synchronize { @writes.share { replace(&) } }

  def replace
    before = read
    after = yield(before)
    save(after) unless after == before
  end

  def read
    return {} unless File.exist?(@path)

    JSON.parse(File.read(@path, encoding: Encoding::UTF_8)).transform_values do |run|
      told = run.fetch("told")
      Run.new(
        at: Time.new(run.fetch("at")),
        told: told && Told.new(text: told.fetch("text"), at: Time.new(told.fetch("at")))
      )
    end
  end

  def save(runs)
    saved = runs.transform_values do |run|
      told = run.told
      {at: timestamp(run.at), told: told && {text: told.text, at: timestamp(told.at)}}
    end

    Lyre::State::Folder.replace_file(@path, JSON.pretty_generate(saved))
  end

  def timestamp(time) = time.getutc.iso8601(6)
end
