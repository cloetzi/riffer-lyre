# frozen_string_literal: true

require "test_helper"
require "support/profile_folder"

describe Lyre::Extensions::Persona do
  let(:folder) { ProfileFolder.new }
  let(:profile) { Lyre::Profile.new(folder.path) }

  after { folder.remove }

  def prompt_text(extension)
    registrar = extension.trial({})

    assert_instance_of(Riffer::Rig::Registrar, registrar)
    registrar.prompts.fetch(:persona).call
  end

  describe ".problems" do
    it "returns the problem when AGENTS.md is missing, even when the parent folder has one" do
      folder.delete("AGENTS.md")
      folder.write("../AGENTS.md", "Parent instructions.")

      assert_equal(["example/AGENTS.md: file is missing"], Lyre::Extensions::Persona.problems(profile))
    end

    it "returns no problems for a readable AGENTS.md" do
      assert_empty(Lyre::Extensions::Persona.problems(profile))
    end
  end

  describe ".call" do
    it "names the extension persona" do
      assert_equal("persona", Lyre::Extensions::Persona.call(profile).name)
    end

    it "prompts with the text of the profile's AGENTS.md" do
      folder.write("AGENTS.md", "Be terse.")

      assert_equal("Be terse.", prompt_text(Lyre::Extensions::Persona.call(profile)))
    end

    it "keeps the text from before an edit to AGENTS.md, because riffer-rig re-runs the prompt block every turn" do
      folder.write("AGENTS.md", "Be terse.")
      extension = Lyre::Extensions::Persona.call(profile)
      folder.write("AGENTS.md", "Be verbose.")

      assert_equal("Be terse.", prompt_text(extension))
    end
  end
end
