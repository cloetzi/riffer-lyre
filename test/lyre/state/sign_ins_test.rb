# frozen_string_literal: true

require "test_helper"
require "tmpdir"

describe Lyre::State::SignIns do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, "calendar.json") }
  let(:sign_ins) { Lyre::State::SignIns.new(dir, Lyre::State::WriteLock.new(dir)) }

  after { FileUtils.remove_entry(dir) }

  describe "#read" do
    it "is empty for a server without a file" do
      assert_empty(sign_ins.read("calendar"))
    end
  end

  describe "#change" do
    it "writes nothing when nothing changed" do
      sign_ins.change("calendar", &:itself)

      refute_path_exists(path)
    end

    it "keeps what somebody else wrote meanwhile" do
      sign_ins.change("calendar") do
        File.write(path, "{\"url\": \"new\"}")
        {"url" => "mine"}
      end

      assert_equal({"url" => "new"}, sign_ins.read("calendar"))
    end

    it "saves the change in a file that only its owner can read" do
      sign_ins.change("calendar") { |entry| {**entry, "url" => "é"} }

      assert_equal([{"url" => "é"}, 0o600], [sign_ins.read("calendar"), File.stat(path).mode & 0o777])
    end
  end
end
