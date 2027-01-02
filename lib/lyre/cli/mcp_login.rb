# frozen_string_literal: true

require "io/console"

class Lyre::CLI::McpLogin
  FAILED = "could not be signed in to"
  UNCHANGED = "nothing was changed"

  def initialize(server, scopes, sign_in, input:, out:)
    @server = server
    @scopes = scopes
    @sign_in = sign_in
    @input = input
    @out = out
  end

  def run
    authorization = Lyre::Mcp::Authorization.new(
      url: @server.url,
      client: @sign_in.client,
      allowed: method(:allowed?)
    )
    explain(authorization.start(challenge, @scopes))
    client, tokens = authorization.finish(read_parameters)
    @sign_in.save(client, tokens)
    @out.puts("Signed in to #{@server.name}. A running Lyre uses it within seconds.")
  rescue MCP::Client::OAuth::Flow::AuthorizationRefusedError
    raise Lyre::Invalid, [UNCHANGED]
  rescue MCP::Client::OAuth::Flow::AuthorizationError => e
    raise failed(e)
  end

  private

  def challenge
    connection = Lyre::Mcp::Connection.new(
      url: @server.url,
      timeout: @server.timeout,
      headers: @server.headers,
      secrets: @server.secrets
    )
    begin
      found, failure = Lyre::Mcp::Server.try(Lyre::Mcp::Server::CONNECT_SECONDS) { connection.sign_in_challenge }
      raise failed(failure) if failure

      found.to_h
    ensure
      connection.close
    end
  end

  def failed(error)
    Lyre::Invalid.new([Lyre::Mcp::Server.problem_of(@server.name, FAILED, error, @server.secrets)])
  end

  def allowed?(request)
    scopes = request.scopes
    @out.puts(
      "#{@server.name} wants you to sign in at #{Lyre::Printable.of(request.authorization_server)}",
      scopes.empty? ? "and doesn't say what Lyre may do then." : "and to allow Lyre these scopes:",
      scopes.map { |scope| "- #{Lyre::Printable.of(scope)}" },
      "Go on only if you know that address and agree."
    )
    Lyre::CLI::Question.yes?("Go on?", input: @input, out: @out)
  end

  def explain(address)
    @out.puts(
      "",
      "1. Open this address in a browser, on any device, and sign in:",
      "",
      address,
      "",
      "2. The browser then shows an error page, because nothing answers at",
      "   #{Lyre::Mcp::Authorization::REDIRECT}. That is how it should be.",
      "3. Copy the whole address of that page, paste it here and press Enter.",
      "   You won't see what you paste.",
      ""
    )
  end

  def read_parameters
    loop do
      parameters = Lyre::Mcp::Authorization.parameters(read_address)
      return parameters if parameters

      @out.puts("That is not the address of the error page: it has no \"code\" and \"state\". Try again.")
    end
  end

  def read_address
    @out.print("Address: ")
    @out.flush
    line = @input.tty? ? @input.raw(intr: true) { |terminal| terminal.gets("\r") } : @input.gets
    @out.puts
    line || raise(Lyre::Invalid, ["no address was given, so #{UNCHANGED}"])
  end
end
