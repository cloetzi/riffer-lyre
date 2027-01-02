# frozen_string_literal: true

require "fileutils"
require "support/fake_sign_in_server"
require "support/mcp_test_server"
require "tmpdir"

class SignedInFolder
  NEEDED = "MCP server \"calendar\" needs a sign-in: run \"lyre mcp login calendar\""
  CLIENT = {"client_id" => "registered", "token_endpoint_auth_method" => "none"}.freeze

  attr_reader :account, :saved

  def initialize
    @dir = Dir.mktmpdir
    @account = FakeSignInServer.new
    @writes = Lyre::State::WriteLock.new(@dir, patience: 0.1)
    @saved = Lyre::State::SignIns.new(@dir, @writes)
    @running = []
  end

  def run_server(era = :modern, **, &)
    server = McpTestServer.public_send(era, guard: @account.method(:guard), **, &)
    @running << server
    server
  end

  def write(server, tokens: @account.tokens, client_id: nil, client: CLIENT)
    @saved.change("calendar") {
      {"url" => server.url, "client_id" => client_id, "client" => client, "tokens" => tokens}
    }
  end

  def sign_in(url, client_id: nil, client_secret: nil, saved: @saved, **)
    Lyre::Mcp::SignIn.new(name: "calendar", url:, client_id:, client_secret:, saved:, problem: NEEDED, **)
  end

  def tokens = @saved.read("calendar")["tokens"]

  def hold_writes(&) = @writes.alone(&)

  def remove
    @running.each(&:stop)
    @account.stop
    FileUtils.remove_entry(@dir)
  end
end
