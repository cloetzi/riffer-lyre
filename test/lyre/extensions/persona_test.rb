# frozen_string_literal: true

require "test_helper"
require "support/profile_folder"

describe Lyre::Extensions::Persona do
  describe ".load" do
    let(:folder) { ProfileFolder.new }

    after { folder.remove }

    def load = Lyre::Extensions::Persona.load(Lyre::Profile.new(folder.path), {})

    it "returns the problems of the file" do
      folder.delete("AGENTS.md")

      assert_equal(["example/AGENTS.md: file is missing"], load.last)
    end

    it "builds the extension from the text that it read" do
      folder.write("AGENTS.md", "Be terse.")
      loaded, problems = load
      folder.write("AGENTS.md", "Be verbose.")
      registrar = loaded.build(Lyre::Extensions::Mcp.call([], []), nil).trial({})

      assert_equal(
        [{"persona" => "Be terse."}, "Be terse.", []],
        [loaded.contents, registrar.prompts.fetch(:persona).call, problems]
      )
    end
  end

  describe ".call" do
    it "names the extension persona" do
      assert_equal("persona", Lyre::Extensions::Persona.call("Be terse.").name)
    end

    it "prompts with the given text" do
      registrar = Lyre::Extensions::Persona.call("Be terse.").trial({})

      assert_equal("Be terse.", registrar.prompts.fetch(:persona).call)
    end
  end
end
