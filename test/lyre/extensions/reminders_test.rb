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

    it "builds the extension otherwise" do
      assert_equal("reminders", build({"channels" => channels}, episode).name)
    end
  end

  describe ".call" do
    it "offers one tool" do
      assert_equal(["reminders"], Lyre::Extensions::Reminders.call(episode).trial({}).tools.keys)
    end
  end
end
