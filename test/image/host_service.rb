# frozen_string_literal: true

require "socket"

services = Socket.tcp_server_sockets(0)
port = services.first.local_address.ip_port
addresses = Socket.ip_address_list.reject { |address| address.ipv4_loopback? || address.ipv6_loopback? }
targets = addresses.map do |address|
  on_link = address.ipv6_linklocal? ? "#{address.ip_address[/[^%]+/]}%eth0" : address.ip_address
  "#{on_link}:#{port}"
end

puts(targets.join(" "))
$stdout.flush
Socket.accept_loop(services) { |connection, _address| connection.close }
