# frozen_string_literal: true

require "json"
require "time"

class Lyre::State::LastRuns
  Told = Data.define(:text, :at)
  Run = Data.define(:at, :told)

  def initialize(path, writes)
    @path = path
    @writes = writes
    @mutex = Mutex.new
    @runs = File.exist?(path) ? read(path) : {}
  end

  def watch(names, now)
    @mutex.synchronize do
      runs = names.to_h { |name| [name, @runs.fetch(name) { Run.new(at: now, told: nil) }] }
      save(runs) unless runs == @runs
    end
  end

  def last_at(name) = @mutex.synchronize { @runs[name]&.at }

  def last_told(name) = @mutex.synchronize { @runs[name]&.told }

  def start(name, now) = change(name) { |run| run.with(at: now) }

  def tell(name, text, now) = change(name) { |run| run.with(told: Told.new(text:, at: now)) }

  private

  def change(name)
    @mutex.synchronize do
      run = @runs[name]
      save({**@runs, name => yield(run)}) if run
    end
  end

  def read(path)
    JSON.parse(File.read(path, encoding: Encoding::UTF_8)).transform_values do |run|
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

    @writes.share { Lyre::State::Folder.replace_file(@path, JSON.pretty_generate(saved)) }
    @runs = runs
  end

  def timestamp(time) = time.getutc.iso8601(6)
end
