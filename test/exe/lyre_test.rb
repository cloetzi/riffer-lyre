# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"
require "support/profile_folder"

describe "exe/lyre" do
  let(:profile) { ProfileFolder.new(name: "démo") }

  after { profile.remove }

  it "reads arguments, file names and skills as UTF-8 whatever the locale" do
    profile.write_settings("model" => "mock/model")
    profile.write("AGENTS.md", "Réponds en français.")
    profile.write_skill("semaine", description: "Prépare la semaine")
    env = {
      "LC_ALL" => "C",
      "MOCK_API_KEY" => "x",
      "OPENAI_BASE_URL" => nil,
      "ANTHROPIC_BASE_URL" => nil,
      "AZURE_OPENAI_ENDPOINT" => nil
    }
    exe = File.expand_path("../../exe/lyre", __dir__)
    out, status = Open3.capture2(env, RbConfig.ruby, exe, "ask", "--dev", profile.path, "Où ?", err: File::NULL)

    assert_equal(["Mock response. \n", 0], [out, status.exitstatus])
  end
end
