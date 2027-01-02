# frozen_string_literal: true

require "json"
require "securerandom"
require "socket"

code = "ARGV.replace(#{ARGV.inspect})\n#{$stdin.read}"
answer = TCPSocket.open("sandbox", 4000) do |connection|
  connection.puts(JSON.generate({"request" => "run", "workspace" => SecureRandom.hex(4), "code" => code}))
  JSON.parse(connection.readlines.last)
end

puts(answer.fetch("output"), answer["error"].to_s.lines.first)
