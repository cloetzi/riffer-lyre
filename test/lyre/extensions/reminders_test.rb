# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"
require "support/matrix_settings"
require "support/offered_episode"

describe Lyre::Extensions::Reminders do
  let(:folder) { LearnedFolder.new }
  let(:channels) { {"matrix" => MatrixSettings::WRITTEN} }
  let(:episode) {
    OfferedEpisode.build(folder)
  }

  after { folder.remove }

  describe ".load" do
    def build(settings, episode)
      loaded, = Lyre::Extensions::Reminders.load(nil, settings)
      loaded.build(Lyre::Extensions::Mcp.call([], []), episode)
    end

    it "builds nothing without an episode" do
      assert_nil(build({"channels" => channels}, nil))
    end

    it "builds nothing without a channel, because a reminder could reach nobody" do
      assert_nil(build({}, episode))
    end

    it "builds nothing when it is off" do
      assert_nil(build({"channels" => channels, "schedule" => {"chat_jobs" => false}}, episode))
    end

    it "can only offer something when the setting allows it" do
      actions = [{}, {"schedule" => {"offers" => false}}].map do |settings|
        tool = build({"channels" => channels, **settings}, episode).trial({}).tools.fetch("reminders")
        tool.parameters_schema.dig(:properties, "action", :enum)
      end

      assert_equal([%w[list add change remove offer], %w[list add change remove]], actions)
    end

    it "builds the extension otherwise" do
      assert_equal("reminders", build({"channels" => channels}, episode).name)
    end
  end

  describe ".call" do
    def registered(offers) = Lyre::Extensions::Reminders.call(episode, offers:).trial({})

    it "offers one tool" do
      assert_equal(["reminders"], registered(true).tools.keys)
    end

    it "tells the model to offer something only when it can" do
      prompts = [true, false].map { |offers| registered(offers).prompts.fetch(:reminders).call }

      assert_equal([true, false], prompts.map { |prompt| prompt.include?("the action \"offer\"") })
    end
  end
end
