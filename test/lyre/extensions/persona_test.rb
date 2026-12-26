# frozen_string_literal: true

require "test_helper"

describe Lyre::Extensions::Persona do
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
