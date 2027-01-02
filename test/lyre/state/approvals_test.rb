# frozen_string_literal: true

require "test_helper"
require "tmpdir"

describe Lyre::State::Approvals do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, "approvals.json") }
  let(:approvals) { opened }

  after { FileUtils.remove_entry(dir) }

  def opened = Lyre::State::Approvals.new(path, Lyre::State::WriteLock.new(dir))

  def answer(*answers, tool: "create", server: "calendar", to: approvals)
    answers.each { |given| to.note(server, tool, given, Time.at(0)) }
  end

  def allow(times, **) = answer(*[:allowed] * times, **)

  def due? = approvals.hint_due?("calendar", "create")

  describe "#note" do
    it "saves the last answer with its time and the count, and nothing else" do
      answer(:allowed, :allowed)
      saved = {"answer" => "allowed", "at" => "1970-01-01T00:00:00.000000Z", "allowed_in_a_row" => 2, "hinted" => false}

      assert_equal({"calendar" => {"create" => saved}}, JSON.parse(File.read(path)))
    end
  end

  describe "#hint_due?" do
    it "is not due before the fifth yes" do
      allow(4)

      refute_predicate(self, :due?)
    end

    %i[refused timed_out].each do |other|
      it "starts the count again after an answer that is #{other}" do
        allow(4)
        answer(other)
        allow(4)

        refute_predicate(self, :due?)
      end
    end

    it "counts each tool of each server by itself" do
      allow(3)
      allow(2, tool: "delete")
      allow(2, server: "mail")

      refute_predicate(self, :due?)
    end

    it "is due after the fifth yes, also across a restart" do
      allow(3, to: opened)
      allow(2, to: opened)

      assert_predicate(self, :due?)
    end

    it "is due only once" do
      allow(5)
      due?
      allow(5)

      refute(opened.hint_due?("calendar", "create"))
    end

    it "is not due again after a question without an answer" do
      allow(5)
      due?
      answer(:timed_out)
      allow(5)

      refute_predicate(self, :due?)
    end

    it "is due again after a refusal and five more" do
      allow(5)
      due?
      answer(:refused)
      allow(5)

      assert_predicate(self, :due?)
    end
  end
end
