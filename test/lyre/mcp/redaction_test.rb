# frozen_string_literal: true

require "test_helper"

describe Lyre::Mcp::Redaction do
  def redact(text, *secrets) = Lyre::Mcp::Redaction.call(text, secrets)

  describe ".call" do
    it "leaves a text as it is when there are no secrets" do
      assert_equal("café", redact("café"))
    end

    it "replaces every secret wherever it stands" do
      assert_equal("[secret] and [secret], [secret]", redact("one and two, one", "one", "two"))
    end

    it "replaces a whole secret that starts with another one" do
      assert_equal("key [secret]", redact("key abcdef", "abc", "abcdef"))
    end

    it "takes a secret literally" do
      assert_equal("abc [secret]", redact("abc a.c", "a.c"))
    end

    %w[a/b+c*~é a%2Fb%2Bc%2A%7E%C3%A9 a%2fb%2bc%2a%7e%c3%a9 a/b%2Bc*%7E%C3%A9].each do |written|
      it "replaces a secret written as #{written}" do
        assert_equal("GET /[secret]/mcp", redact("GET /#{written}/mcp", "a/b+c*~é"))
      end
    end

    ["a b", "a%20b", "a+b"].each do |written|
      it "replaces a secret with a space written as #{written}" do
        assert_equal("?key=[secret]", redact("?key=#{written}", "a b"))
      end
    end

    it "replaces a secret whose surrounding whitespace is gone" do
      assert_equal("Bearer [secret]", redact("Bearer abc", " abc\n"))
    end

    it "replaces a secret in a text that is not valid UTF-8" do
      assert_equal("\xFF [secret]", redact("\xFF é", "é"))
    end

    it "replaces a secret from an environment that is not marked as UTF-8" do
      assert_equal("[secret]", redact("é", "é".dup.force_encoding(Encoding::US_ASCII)))
    end
  end
end
