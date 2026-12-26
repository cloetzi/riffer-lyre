# frozen_string_literal: true

require "test_helper"
require "support/jobs"
require "tmpdir"

describe Lyre::Daemon::QuietRun do
  let(:dir) { Dir.mktmpdir }
  let(:last_runs) { Lyre::State::LastRuns.new(File.join(dir, "last-run.json"), Lyre::State::WriteLock.new(dir)) }
  let(:now) { Time.utc(2026, 12, 26, 9, 30) }
  let(:log) { [] }
  let(:said) { [] }
  let(:asked) { [] }

  before { last_runs.watch(["check"], now - 1800) }

  after { FileUtils.remove_entry(dir) }

  def quiet_run(outcome, room: "!home")
    turn = Object.new
    seen = asked
    turn.define_singleton_method(:call) { |*arguments| (seen << arguments) && outcome }
    router = Object.new
    texts = said
    router.define_singleton_method(:last_room) { room }
    router.define_singleton_method(:say) { |id, text, job:| texts << [id, text, job] }
    Lyre::Daemon::QuietRun.new(
      Jobs.build(name: "check", quiet: true),
      last_runs,
      router,
      turn,
      at: now,
      log: log.method(:<<).to_proc
    )
  end

  describe "#run" do
    it "asks nothing before anyone has written on the channel" do
      quiet_run([:completed, "Rain."], room: nil).run

      assert_equal([[], ["job check: skipped, because nobody has written on matrix yet"]], [asked, log])
    end

    [[:cancelled, nil], [:completed, nil], [:max_steps, "Rain"]].each do |outcome|
      it "says nothing after a turn that gives #{outcome}" do
        quiet_run(outcome).run

        assert_equal([[], ["job check: ended without an answer: #{outcome.first}"]], [said, log])
      end
    end

    it "says nothing when the answer is only NOTHING" do
      quiet_run([:completed, "NOTHING"]).run

      assert_equal([[], nil, ["job check: had nothing to say"]], [said, last_runs.last_told("check"), log])
    end

    it "says the answer, and gives it to the next run" do
      2.times { quiet_run([:completed, "The dentist is at 10."]).run }
      told = Lyre::State::LastRuns::Told.new(text: "The dentist is at 10.", at: now)
      texts = [nil, told].map { |last| Lyre::Schedule::Request.quiet_text(Jobs.build(name: "check"), now, last) }

      assert_equal(
        [[["check-#{now.to_i}", "The dentist is at 10.", "check"]] * 2, texts.map { |text| ["!home", text] }],
        [said, asked]
      )
    end

    it "counts as the last run, however it ends" do
      quiet_run([:cancelled, nil]).run

      assert_equal(now, last_runs.last_at("check"))
    end
  end

  describe "#give_up" do
    it "does nothing, because the next run comes anyway" do
      quiet_run([:completed, "Rain."]).give_up

      assert_empty(log)
    end
  end
end
