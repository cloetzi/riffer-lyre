# frozen_string_literal: true

require "test_helper"

describe Lyre::Providers do
  let(:mock_key) { {"MOCK_API_KEY" => "x"} }
  let(:local) { Lyre::Config::Provider.new(name: "local", url: "https://a.example/v1", key: nil, options: {}) }

  after { Riffer::Providers::Repository.unregister("local") }

  def prepare(*names, providers: [], env: mock_key)
    models = names.map { |name| Lyre::Config::Model.new(role: "chat", name:, reasoning: nil) }
    Lyre::Providers.prepare(providers, models, env:)
  end

  def problems(...) = assert_raises(Lyre::Invalid) { prepare(...) }.problems

  describe "ENDPOINT_VARIABLES" do
    it "names what the openai gem reads and every endpoint variable riffer's providers name" do
      sources = Dir[File.join(Gem.loaded_specs.fetch("riffer").full_gem_path, "lib/riffer/providers/**/*.rb")]
      names = sources.flat_map { |source|
        File.read(source).scan(/["']([A-Z0-9_]+_(?:BASE_URL|ENDPOINT|URL|HOST))["']/)
      }

      read_by_openai = %w[OPENAI_BASE_URL OPENAI_CUSTOM_HEADERS]

      assert_equal((read_by_openai + names.flatten).uniq.sort, Lyre::Providers::ENDPOINT_VARIABLES.sort)
    end
  end

  describe ".prepare" do
    %w[OPENAI_BASE_URL ANTHROPIC_BASE_URL AZURE_OPENAI_ENDPOINT OPENAI_CUSTOM_HEADERS].each do |name|
      it "refuses to start when #{name} is set" do
        assert_equal(
          ["#{name} is set; unset it, because the environment may not decide where conversations are sent"],
          problems("mock/model", env: {**mock_key, name => "https://elsewhere.example"})
        )
      end
    end

    it "names the missing key of every model's provider once" do
      assert_equal(
        %w[mock anthropic].map { |name| "model provider \"#{name}\" has no api_key in the environment" },
        problems("mock/model", "mock/big", "anthropic/model", env: {})
      )
    end

    it "refuses a provider whose gem is missing" do
      assert_equal(
        ["Could not load aws-sdk-bedrockruntime. Please ensure that the aws-sdk-bedrockruntime gem is installed."],
        problems("amazon_bedrock/model", env: {"AWS_REGION" => "x"})
      )
    end

    it "accepts a provider of the profile without a key in the environment" do
      assert_nil(prepare("local/org/qwen:4b", providers: [local], env: {}))
    end

    it "makes a provider of the profile the same class on every lookup" do
      prepare("local/qwen", providers: [local])

      assert_same(*Array.new(2) { Riffer::Providers::Repository.find("local") })
    end
  end
end
