# frozen_string_literal: true

require "json"
require "rbconfig"
require "socket"

class FakeHomeserver
  WAIT_SECONDS = 20

  def initialize(folder)
    @mutex = Mutex.new
    @messages = []
    @transactions = []
    @sent = Queue.new
    @listener = TCPServer.new("127.0.0.1", 0)
    install_program(File.join(folder, "lyre-matrix"))
    @accepting = Thread.new { loop { serve(@listener.accept) } }
  end

  def say(text, room:, sender:)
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
          attachments: []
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
    return unless command.fetch("command") == "send"

    transaction = command.fetch("transaction")
    @sent << command.values_at("room", "text") unless @transactions.include?(transaction)
    @transactions |= [transaction]
    @mutex.synchronize { write(event: "sent", request: command.fetch("request"), id: "$#{transaction}") }
  end

  def write(event) = @connected.puts(JSON.generate(event))
end
