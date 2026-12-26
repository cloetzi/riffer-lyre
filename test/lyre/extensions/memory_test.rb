# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"

describe Lyre::Extensions::Memory do
  let(:folder) { LearnedFolder.new }

  after { folder.remove }

  def episode
    Lyre::Extensions::Episode.new(
      id: "a",
      sessions: folder.sessions,
      learned: folder.learned,
      note: nil,
      source: lambda {
        "owner"
      },
      tell: -> (_line) { }
    )
  end

  describe ".load" do
    def build(settings, episode)
      loaded, = Lyre::Extensions::Memory.load(nil, settings)
      loaded.build(Lyre::Extensions::Mcp.call([], []), episode)
    end

    it "builds nothing without an episode" do
      assert_nil(build({}, nil))
    end

    it "builds nothing when it is off" do
      assert_nil(build({"learning" => {"memory" => "off"}}, episode))
    end

    it "builds the extension otherwise" do
      assert_equal("memory", build({"learning" => {"memory" => "auto"}}, episode).name)
    end
  end

  describe ".call" do
    it "offers one tool" do
      registrar = Lyre::Extensions::Memory.call(episode, max_chars: 1).trial({})

      assert_equal(["remember"], registrar.tools.keys)
    end
  end
end
