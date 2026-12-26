# frozen_string_literal: true

require "test_helper"

describe Lyre::Config::Merge do
  let(:shared_path) { "_shared/settings.json" }
  let(:profile_path) { "example/.riffer/settings.json" }

  def merge(shared, profile)
    Lyre::Config::Merge.call(shared:, shared_path:, profile:, profile_path:)
  end

  def assert_merged(settings, sources, result)
    assert_equal(settings, result.settings)
    assert_equal(sources, result.sources)
  end

  describe ".call" do
    it "takes everything from the profile when nothing is shared" do
      assert_merged({"model" => "a/b"}, {"model" => profile_path}, merge({}, {"model" => "a/b"}))
    end

    it "merges hashes key by key at every level" do
      result = merge(
        {"model" => "a/b", "outer" => {"inner" => {"kept" => 1, "changed" => 1}}},
        {"outer" => {"inner" => {"changed" => 2, "added" => 2}}}
      )

      assert_merged(
        {"model" => "a/b", "outer" => {"inner" => {"kept" => 1, "changed" => 2, "added" => 2}}},
        {
          "model" => shared_path,
          "outer.inner.kept" => shared_path,
          "outer.inner.changed" => profile_path,
          "outer.inner.added" => profile_path
        },
        result
      )
    end

    it "replaces an array instead of joining it" do
      result = merge({"extensions" => {"disabled" => %w[a b]}}, {"extensions" => {"disabled" => ["c"]}})

      assert_merged({"extensions" => {"disabled" => ["c"]}}, {"extensions.disabled" => profile_path}, result)
    end

    it "replaces a server defined in both files as a whole" do
      result = merge(
        {"mcp" => {"servers" => {"calendar" => {"url" => "https://a.example", "auth" => {"key" => ["KEY"]}}}}},
        {"mcp" => {"servers" => {"calendar" => {"url" => "https://b.example"}}}}
      )

      assert_merged(
        {"mcp" => {"servers" => {"calendar" => {"url" => "https://b.example"}}}},
        {"mcp.servers.calendar.url" => profile_path},
        result
      )
    end

    it "replaces a provider defined in both files as a whole" do
      result = merge(
        {"providers" => {"local" => {"url" => "https://a.example", "key" => ["KEY"]}}},
        {"providers" => {"local" => {"url" => "https://b.example"}}}
      )

      assert_merged(
        {"providers" => {"local" => {"url" => "https://b.example"}}},
        {"providers.local.url" => profile_path},
        result
      )
    end

    it "keeps the servers that only one file defines" do
      result = merge(
        {"mcp" => {"servers" => {"calendar" => {"timeout" => 1}}}},
        {"mcp" => {"servers" => {"mail" => {"timeout" => 2}}}}
      )

      assert_merged(
        {"mcp" => {"servers" => {"calendar" => {"timeout" => 1}, "mail" => {"timeout" => 2}}}},
        {"mcp.servers.calendar.timeout" => shared_path, "mcp.servers.mail.timeout" => profile_path},
        result
      )
    end

    it "takes the profile's plain value over a shared hash" do
      assert_merged({"mcp" => 1}, {"mcp" => profile_path}, merge({"mcp" => {"servers" => {}}}, {"mcp" => 1}))
    end

    it "takes the profile's hash over a shared plain value" do
      result = merge({"mcp" => 1}, {"mcp" => {"servers" => {}}})

      assert_merged({"mcp" => {"servers" => {}}}, {"mcp.servers" => profile_path}, result)
    end

    it "takes the profile's null over a shared value" do
      assert_merged({"model" => nil}, {"model" => profile_path}, merge({"model" => "a/b"}, {"model" => nil}))
    end

    it "keeps the shared values under a hash the profile leaves empty" do
      result = merge({"extensions" => {"disabled" => ["a"]}}, {"extensions" => {}})

      assert_merged({"extensions" => {"disabled" => ["a"]}}, {"extensions.disabled" => shared_path}, result)
    end

    it "counts an array, a plain value, null and an empty hash as one leaf each" do
      settings = {"array" => [{"a" => 1}], "plain" => false, "null" => nil, "hash" => {}}

      assert_equal(settings.transform_values { shared_path }, merge(settings, {}).sources)
    end
  end

  describe ".leaves" do
    it "keys each value by its dotted path, keeping arrays and empty hashes whole" do
      assert_equal(
        {"model" => "a/b", "outer.list" => [1, 2], "outer.empty" => {}},
        Lyre::Config::Merge.leaves({"model" => "a/b", "outer" => {"list" => [1, 2], "empty" => {}}})
      )
    end
  end
end
