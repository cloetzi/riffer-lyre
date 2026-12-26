# frozen_string_literal: true

require "test_helper"
require "tmpdir"

describe Lyre::Extensions::Persona do
  def prompt_text(extension)
    registrar = extension.trial({})

    assert_instance_of(Riffer::Rig::Registrar, registrar)
    registrar.prompts.fetch(:persona).call
  end

  def with_default_external(encoding)
    previous = Encoding.default_external
    Encoding.default_external = encoding
    yield
  ensure
    Encoding.default_external = previous
  end

  describe ".call" do
    it "names the extension persona" do
      Dir.mktmpdir do |dir|
        assert_equal("persona", Lyre::Extensions::Persona.call(File.join(dir, "AGENTS.md")).name)
      end
    end

    it "prompts with nothing when the profile has no AGENTS.md" do
      Dir.mktmpdir do |dir|
        assert_nil(prompt_text(Lyre::Extensions::Persona.call(File.join(dir, "AGENTS.md"))))
      end
    end

    it "ignores an AGENTS.md in the parent folder" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "AGENTS.md"), "Parent instructions.")
        profile = File.join(dir, "profile")
        Dir.mkdir(profile)

        assert_nil(prompt_text(Lyre::Extensions::Persona.call(File.join(profile, "AGENTS.md"))))
      end
    end

    it "prompts with the text of the profile's AGENTS.md" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "AGENTS.md"), "Be terse.")

        assert_equal("Be terse.", prompt_text(Lyre::Extensions::Persona.call(File.join(dir, "AGENTS.md"))))
      end
    end

    it "reads AGENTS.md as UTF-8 whatever the locale's encoding" do
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "AGENTS.md"), "Dis café.")
        extension = with_default_external(Encoding::US_ASCII) {
          Lyre::Extensions::Persona.call(File.join(dir, "AGENTS.md"))
        }

        assert_equal("Dis café.", prompt_text(extension))
      end
    end

    it "keeps the text from before an edit to AGENTS.md, because riffer-rig re-runs the prompt block every turn" do
      Dir.mktmpdir do |dir|
        path = File.join(dir, "AGENTS.md")
        File.write(path, "Be terse.")
        extension = Lyre::Extensions::Persona.call(File.join(dir, "AGENTS.md"))
        File.write(path, "Be verbose.")

        assert_equal("Be terse.", prompt_text(extension))
      end
    end
  end
end
