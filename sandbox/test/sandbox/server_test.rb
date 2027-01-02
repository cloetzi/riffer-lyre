# frozen_string_literal: true

require "test_helper"
require "support/running_sandbox"
require "open3"
require "rbconfig"

describe Sandbox::Server do
  let(:sandbox) { RunningSandbox.new }
  let(:requests) { read_lines("requests") }
  let(:answers) { read_lines("answers") }
  let(:refusal) { {"event" => "refused", "reason" => Sandbox::Server::NOT_UNDERSTOOD} }

  after { sandbox.close }

  def read_lines(name)
    File.readlines("test/fixtures/sandbox_protocol/#{name}.jsonl").map { |line| JSON.parse(line) }
  end

  def answer_to(line) = JSON.parse(sandbox.write(line).read)

  describe "#serve" do
    it "refuses what isn't a request" do
      lines = [
        "{",
        "[]",
        *[
          {"request" => "run", "workspace" => "../a", "code" => "1"},
          {"request" => "keep", "workspaces" => "a"},
          {"request" => "keep", "workspaces" => [1]},
          {"request" => "keep", "workspaces" => ["../a"]},
          {"request" => "reset", "workspace" => 1},
          {"request" => "run", "workspace" => "a"},
          {"request" => "run", "workspace" => "a", "code" => "1", "files" => "x"},
          {"request" => "run", "workspace" => "a", "code" => "1", "files" => [1]},
          {"request" => "run", "workspace" => "a", "path" => "x"},
          {"request" => "put", "workspace" => "a", "path" => "x", "size" => "1"},
          {"request" => "put", "workspace" => "a", "path" => "x", "size" => -1}
        ].map { |request| JSON.generate(request) },
        "x" * (Sandbox::Server::LONGEST_LINE - 1)
      ]

      assert_equal([refusal], lines.map { |line| answer_to(line) }.uniq)
    end

    it "refuses a file that is too large before it comes" do
      line = JSON.generate(requests.fetch(1).merge("size" => Sandbox::LARGEST_FILE + 1))

      assert_equal({"event" => "refused", "reason" => Sandbox::Folders::TOO_LARGE}, answer_to(line))
    end

    it "stores no file that was cut off" do
      connection = sandbox.write(JSON.generate(requests.fetch(1)), "abc")
      connection.close_write

      assert_equal(["", []], [connection.read, Dir.children(sandbox.workspaces)])
    end

    it "answers each request of the protocol" do
      run, put, get, reset, reset_all, run_with_files, keep = requests
      found = [
        sandbox.ask(run),
        sandbox.ask(put, "a,b\n1\n"),
        sandbox.ask(get),
        sandbox.ask(reset),
        sandbox.ask(get),
        sandbox.ask(reset_all),
        sandbox.ask(run_with_files),
        sandbox.ask(keep)
      ]
      started, finished, stored, file, done, refused, missing = answers.map { |answer| "#{JSON.generate(answer)}\n" }

      assert_equal(
        [[started, finished], [stored], [file, "a,b\n", "1\n"], [done], [refused], [done], [missing], [done]],
        found
      )
    end

    it "stops the code of a caller who hangs up, and has lost nothing for the next" do
      sandbox.run("a", "x = 1")
      connection = sandbox.write(JSON.generate(requests.first.merge("workspace" => "a", "code" => "sleep")))
      connection.gets
      connection.close

      assert_equal(["1", false], sandbox.run("a", "x").values_at("value", "lost"))
    end

    it "keeps what a caller who hung up while waiting wanted reset" do
      sandbox.run("a", "x = 1")
      first = sandbox.write(JSON.generate(requests.first.merge("code" => "sleep 0.5")))
      first.gets
      sandbox.write(JSON.generate(requests.last)).close
      first.read

      assert_equal("1", sandbox.run("a", "x").fetch("value"))
    end

    it "runs nothing for a caller who hung up while waiting" do
      first = sandbox.write(JSON.generate(requests.first.merge("code" => "sleep 0.5")))
      first.gets
      sandbox.write(JSON.generate(requests.first.merge("code" => "x = 1"))).close
      first.read

      assert_equal("nil", sandbox.run("room-1", "defined?(x)").fetch("value"))
    end

    it "queries in one run what an earlier one loaded" do
      sandbox.ask({"request" => "put", "workspace" => "a", "path" => "orders.csv", "size" => 16}, "item,sum\na,1\nb,2")
      sandbox.run("a", "require 'csv'; orders = CSV.read('orders.csv', headers: true)")

      assert_equal("3", sandbox.run("a", "orders.sum { |order| order['sum'].to_i }").fetch("value"))
    end

    describe "when nobody runs anything for long" do
      let(:sandbox) { RunningSandbox.new(idle_seconds: 0.2) }

      it "ends the process that has the values" do
        sandbox.run("a", "x = 1")
        sleep(0.5)

        assert_equal([false, true], sandbox.run("a", "1").values_at("new_folder", "new_values"))
      end
    end

    it "is what the program runs until it is told to end" do
      folders = Array.new(2) { Dir.mktmpdir }
      program = File.expand_path("../../server.rb", __dir__)
      output, process = Open3.pipeline_r([RbConfig.ruby, program, "127.0.0.1", "0", *folders])
      connection = TCPSocket.new("127.0.0.1", Integer(output.gets[/\d+$/]))
      connection.puts(JSON.generate(requests.first))
      found = connection.readlines.map { |line| JSON.parse(line) }
      Process.kill("TERM", process.first.pid)

      assert_equal([answers.take(2), true], [found, process.first.value.success?])
    ensure
      [connection, output].compact.each(&:close)
      folders.each { |folder| FileUtils.remove_entry(folder) }
    end
  end
end
