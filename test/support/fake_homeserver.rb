# frozen_string_literal: true

require "json"
require "rbconfig"
require "socket"

class FakeHomeserver
  WAIT_SECONDS = 20
  VOICE = {kind: "voice", media_type: "audio/ogg", size: 4, filename: nil, reference: "voice"}.freeze
  TABLE = {kind: "file", media_type: "text/csv", size: 30, filename: "my hikes.csv", reference: "table"}.freeze
  CONTENTS = {"voice" => "OggS", "table" => "peak,km\nSeymour,9\nStrachan,10\n"}.freeze

  attr_reader :fetched

  def initialize(folder)
    @folder = folder
    @fetched = []
    @mutex = Mutex.new
    @messages = []
    @transactions = []
    @sent = Queue.new
    @listener = TCPServer.new("127.0.0.1", 0)
    install_program(File.join(folder, "lyre-matrix"))
    @accepting = Thread.new { loop { serve(@listener.accept) } }
  end

  def say(text, room:, sender:, attachments: [])
    @mutex.synchronize do
      number = @messages.size + 1
      sent_at_ms = (Time.now.to_r * 1000).to_i
      @messages <<
        {
          event: "message",
          room:,
          sender:,
          id: "$#{number}",
          sent_at_ms:,
          text:,
          reply_to: nil,
          attachments:
        }
      deliver(number) if @connected
    end
  end

  def take(count) = Array.new(count) { @sent.pop(timeout: WAIT_SECONDS) }

  def rest = Array.new(@sent.size) { @sent.pop }

  def close
    @accepting.kill.join
    @listener.close
  end

  private

  def install_program(path)
    File.write(
      path,
      <<~RUBY
        #!#{RbConfig.ruby}
        require "socket"
        homeserver = TCPSocket.new("127.0.0.1", #{@listener.addr[1]})
        Thread.new { IO.copy_stream(homeserver, $stdout) }
        IO.copy_stream($stdin, homeserver)
      RUBY
    )
    File.chmod(0o700, path)
  end

  def serve(connection)
    position = JSON.parse(connection.gets).fetch("position").to_i
    @mutex.synchronize do
      @connected = connection
      write(event: "ready")
      (position + 1).upto(@messages.size) { |number| deliver(number) }
    end

    connection.each_line { |line| receive(JSON.parse(line)) }
    @mutex.synchronize { @connected = nil }
  end

  def deliver(number)
    write(@messages.fetch(number - 1))
    write(event: "position", position: number.to_s)
  end

  def receive(command)
    case command.fetch("command")
    when "send"
      take_sent(command) { command.fetch("text") }
    when "send_file"
      file = command.fetch("file")
      take_sent(command) { [file.fetch("filename"), File.read(file.fetch("path")), file.fetch("caption")] }
    when "fetch"
      hand_over_file(command)
    end
  end

  def hand_over_file(command)
    request = command.fetch("request")
    reference = command.fetch("reference")
    @fetched << reference
    file = File.join(@folder, "attachment-#{request}")
    File.write(file, CONTENTS.fetch(reference))
    @mutex.synchronize { write(event: "fetched", request:, file:) }
  end

  def take_sent(command)
    transaction = command.fetch("transaction")
    @mutex.synchronize { write(event: "sent", request: command.fetch("request"), id: "$#{transaction}") }
    @sent << [command.fetch("room"), yield] unless @transactions.include?(transaction)
    @transactions |= [transaction]
  end

  def write(event) = @connected.puts(JSON.generate(event))
end
