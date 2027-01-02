# frozen_string_literal: true

require "test_helper"
require "support/fake_files"
require "support/running_sandbox"

describe Lyre::Sandbox do
  let(:listener) { TCPServer.new("127.0.0.1", 0) }
  let(:client) { client_of(listener.local_address.ip_port) }
  let(:finished) { JSON.parse(File.readlines("test/fixtures/sandbox_protocol/answers.jsonl").fetch(1)) }

  after { listener.close }

  def client_of(port, **) = Lyre::Sandbox.new("127.0.0.1:#{port}", **)

  def run_code(client, code = "1 + 1", files: nil) = client.run("room-1", code, files) { false }

  def failed(reason) = Lyre::Sandbox::Failed.new(reason:)

  def answering(*lines)
    server = Thread.new do
      connection = listener.accept
      request = connection.gets
      lines.each { |line| connection.write(line.is_a?(Hash) ? "#{JSON.generate(line)}\n" : line) }
      connection.close
      request
    end

    result = yield
    [result, server.value]
  end

  def serve_one(answer)
    connection = listener.accept
    request = JSON.parse(connection.gets)
    connection.read(request["size"].to_i)
    connection.puts(JSON.generate(answer))
    connection.close
    request.fetch("request")
  end

  def result_of(*lines) = answering({"event" => "started"}, *lines) { run_code(client) }.first

  describe ".address?" do
    it "takes a name or an address with a port" do
      addresses = %w[sandbox:4000 10.0.0.2:4000 \[::1\]:4000 sandbox.example.org:65535]

      assert_equal(addresses, addresses.select { |address| Lyre::Sandbox.address?(address) })
    end
  end

  describe "the resets" do
    let(:requests) { File.readlines("test/fixtures/sandbox_protocol/requests.jsonl").map { |line| JSON.parse(line) } }

    def reset(client = self.client()) = client.reset?("room-1") { false }

    it "are not done while the sandbox can't be reached, is busy or refuses" do
      busy = client_of(listener.local_address.ip_port, turn_seconds: 0.2)
      found = [reset(busy), answering({"event" => "refused", "reason" => "Full."}) { reset }.first]
      listener.close

      assert_equal([false, false, false], [*found, reset(client_of(1))])
    end

    it "send the requests of the protocol" do
      found = [
        -> { reset },
        -> { client.reset_all? { false } },
        -> { client.keep?(["room-1"]) { false } }
      ].map { |call| answering({"event" => "reset"}, &call) }

      assert_equal(
        [*requests[3, 2], requests.last].map { |request| [true, request] },
        found.map { |done, sent|
          [done, JSON.parse(sent)]
        }
      )
    end
  end

  describe "#run" do
    it "says that the sandbox can't be reached, and tries again the next time" do
      port = listener.local_address.ip_port
      listener.close
      first = run_code(client_of(port))
      second = TCPServer.open("127.0.0.1", port) do |again|
        Thread.new { again.accept.close }
        run_code(client_of(port))
      end

      assert_equal([failed(Lyre::Sandbox::UNREACHABLE), failed(Lyre::Sandbox::BROKEN_OFF)], [first, second])
    end

    it "says that the sandbox has no such name" do
      assert_equal(
        failed(Lyre::Sandbox::UNREACHABLE),
        Lyre::Sandbox.new("no-sandbox.invalid:4000").run("a", "1") { false }
      )
    end

    it "gives up when its turn doesn't come" do
      busy = client_of(listener.local_address.ip_port, turn_seconds: 0.2)

      assert_equal(failed(Lyre::Sandbox::BUSY), run_code(busy))
    end

    it "gives up when the code has started and no answer comes" do
      slow = client_of(listener.local_address.ip_port, run_seconds: 0.2)
      server = Thread.new { listener.accept.tap { |connection| connection.puts("{\"event\":\"started\"}") } }

      assert_equal(failed(Lyre::Sandbox::SILENT), run_code(slow))
    ensure
      server.value.close
    end

    it "hangs up when it is stopped, before and after the code started" do
      hung_up = [[], ["{\"event\":\"started\"}"]].map do |lines|
        server = Thread.new do
          connection = listener.accept
          connection.gets
          connection.puts(*lines) if lines.any?
          connection.read
        end

        asked = 0
        [client.run("a", "1") { (asked += 1) > 3 }, server.value]
      end

      assert_equal([[nil, ""], [nil, ""]], hung_up)
    end

    it "passes on why the sandbox refused" do
      result, = answering({"event" => "refused", "reason" => "Full."}) { run_code(client) }

      assert_equal(failed("The sandbox refused to run the code: Full."), result)
    end

    it "says that the connection broke off" do
      assert_equal(failed(Lyre::Sandbox::BROKEN_OFF), result_of)
    end

    it "takes only the answers that it knows" do
      starts = [{"event" => "other"}, {"event" => "missing"}, {"event" => "refused"}, "{\n", "[]\n"].map do |line|
        answering(line) { run_code(client) }.first
      end

      ends = [
        finished.merge("event" => "file"),
        finished.merge("output" => nil),
        finished.merge("value" => 2),
        finished.merge("error" => "x" * 20_000),
        finished.merge("lost" => "no"),
        finished.except("new_values"),
        "\xFF\n",
        "x" * 500_000
      ].map { |line| result_of(line) }

      assert_equal([failed(Lyre::Sandbox::NOT_UNDERSTOOD)], (starts + ends).uniq)
    end

    it "sends the request of the protocol and gives its answer" do
      result, request = answering({"event" => "started"}, finished) { run_code(client) }

      assert_equal(
        [
          JSON.parse(File.readlines("test/fixtures/sandbox_protocol/requests.jsonl").first),
          Lyre::Sandbox::Ran.new(**finished.except("event").transform_keys(&:to_sym), not_taken: [])
        ],
        [JSON.parse(request), result]
      )
    end

    it "takes no missing files when there are none, and none twice" do
      missing = {"event" => "missing", "paths" => ["a"]}
      server = Thread.new { [missing, missing, {"event" => "stored"}, missing].map { |answer| serve_one(answer) } }
      found = [run_code(client), run_code(client, files: FakeFiles.new({"a" => "1"}))]

      assert_equal(
        [[failed(Lyre::Sandbox::NOT_UNDERSTOOD)] * 2, %w[run run put run]],
        [found, server.value]
      )
    end

    it "gives up when the sandbox is gone before it has the files, or before the code ran again" do
      files = FakeFiles.new({"a" => "1"})
      missing = {"event" => "missing", "paths" => ["a"]}
      found = [[missing, []], [missing, {"event" => "stored"}, {"event" => "refused", "reason" => "Full."}]].map do |
          answers
        |
        server = Thread.new { answers.each { |answer| serve_one(answer) } }
        run_code(client, files:).tap { server.join }
      end

      assert_equal(
        [failed(Lyre::Sandbox::NOT_UNDERSTOOD), failed("The sandbox refused to run the code: Full.")],
        found
      )
    end

    it "sends only files that it has, and names those that the sandbox didn't take" do
      missing = {"event" => "missing", "paths" => ["a", "gone", "/etc/passwd", 1]}
      refused = {"event" => "refused", "reason" => "Full."}
      server = Thread.new do
        [missing, refused].each { |answer| serve_one(answer) }
        connection = listener.accept
        request = connection.gets
        [{"event" => "started"}, finished].each { |answer| connection.puts(JSON.generate(answer)) }
        connection.close
        JSON.parse(request).fetch("files")
      end

      result = run_code(client, files: FakeFiles.new({"a" => "1", "gone" => nil}))

      assert_equal([%w[a gone], []], [result.not_taken, server.value])
    end

    it "puts the owner's files in where they are missing, and leaves the others as the code changed them" do
      sandbox = RunningSandbox.new
      client = client_of(sandbox.port)
      contents = {"received/a.csv" => "one"}
      files = FakeFiles.new(contents)
      code = "found = Dir['received/*'].sort.map { File.read(it) }; File.write('received/a.csv', 'mine'); found"
      first = run_code(client, code, files:)
      contents["received/b.csv"] = "two"
      second = run_code(client, code, files:)

      assert_equal(
        [["[\"one\"]", true], ["[\"mine\", \"two\"]", false]],
        [first, second].map { |result| [result.value, result.new_folder] }
      )
    ensure
      sandbox.close
    end

    it "takes the longest answer that the sandbox gives" do
      sandbox = RunningSandbox.new
      result = run_code(client_of(sandbox.port), "puts \"\\0\" * 20_000; \"\\0\" * 20_000")

      assert_equal([true, true], [result.output, result.value].map { |text| text.end_with?(" bytes.]") })
    ensure
      sandbox.close
    end
  end

  describe "#read" do
    def read(client = self.client(), path = "a", &stopped) = client.read("room-1", path, &stopped || -> { false })

    def not_given = failed(Lyre::Sandbox::NOT_GIVEN)

    it "says so when the sandbox doesn't give the file" do
      answers = [
        [],
        ["[]\n"],
        [{"event" => "other"}],
        [{"event" => "refused"}],
        [{"event" => "file", "size" => "1"}],
        [{"event" => "file", "size" => Lyre::Attachments::MAX_BYTES + 1}],
        [{"event" => "file", "size" => 2}, "a"]
      ]

      assert_equal([not_given], answers.map { |lines| answering(*lines) { read }.first }.uniq)
    end

    it "gives up on a file that doesn't end, and on a turn that was stopped" do
      silent = lambda do |client, &stopped|
        server = Thread.new do
          connection = listener.accept
          connection.puts("{\"event\":\"file\",\"size\":2}")
          connection.read
        end

        read(client, &stopped).tap { server.join }
      end

      asked = 0
      late = silent.call(client_of(listener.local_address.ip_port, run_seconds: 0.2)) { false }
      stopped = silent.call(client) { (asked += 1) > 2 }

      assert_equal([not_given, nil], [late, stopped])
    end

    it "gives nothing when it was stopped before the sandbox answered" do
      assert_nil(answering { read { true } }.first)
    end

    it "gives the bytes, and only as many as were announced" do
      announced, = answering({"event" => "file", "size" => 2}, "\xFF\n\n".b) { read }

      assert_equal("\xFF\n".b, announced.b)
    end

    it "gives a file of the workspace, and none outside it" do
      sandbox = RunningSandbox.new
      client = client_of(sandbox.port)
      run_code(client, "File.binwrite('a', 'x' * 200_000)")

      assert_equal(
        ["x" * 200_000, failed(Sandbox::Folders::OUTSIDE)],
        [read(client), read(client, "../../etc/passwd")]
      )
    ensure
      sandbox.close
    end
  end
end
