# frozen_string_literal: true

require "test_helper"
require "pty"
require "stringio"
require "support/signed_in_folder"
require "support/typing_owner"

describe Lyre::CLI::McpLogin do
  let(:folder) { SignedInFolder.new }
  let(:account) { folder.account }
  let(:server) { folder.run_server { |mcp| mcp } }
  let(:out) { StringIO.new }

  after { folder.remove }

  def settings(url)
    Lyre::Config::Server.new(
      name: "calendar",
      url:,
      headers: {},
      secrets: ["hunter-url"],
      oauth: nil,
      allow: [],
      ask: [],
      timeout: 5,
      max_result: 100
    )
  end

  def login(*answers, url: server.url, scopes: [])
    input = TypingOwner.new(out, answers)
    Lyre::CLI::McpLogin.new(settings(url), scopes, folder.sign_in(url), input:, out:).run
  rescue Lyre::Invalid => e
    e.problems
  end

  def approve = -> (address) { "#{account.approve(address)}\n" }

  describe "#run" do
    it "says why the server can't be reached, without a secret" do
      server.stop
      problem, = login(url: "#{server.url}?key=hunter-url")

      assert_match(/\AMCP server "calendar" could not be signed in to: (?!.*hunter)/, problem)
    end

    it "changes nothing when the input ends" do
      assert_equal([["no address was given, so nothing was changed"], nil], [login("y\n"), folder.tokens])
    end

    it "asks again when the pasted text is not the address" do
      login("y\n", "done\n", approve)

      assert_match(/^That is not the address of the error page: .* Try again\.\nAddress: $/, out.string)
    end

    it "saves the tokens and never shows what was pasted" do
      login("y\n", approve)

      assert_equal(
        [account.access, [], "Signed in to calendar. A running Lyre uses it within seconds."],
        [folder.sign_in(server.url).access_token, out.string.scan("hunter"), out.string.lines(chomp: true).last]
      )
    end

    it "takes a pasted address of any length from a terminal and does not echo it" do
      shown, tokens = paste_into_terminal { |address| "#{account.approve(address)}&long=#{"x" * 5000}" }

      assert_equal([[], account.access], [shown.scan(/hunter|xxx/), tokens.fetch("access_token")])
    end

    it "changes nothing when the owner does not agree" do
      assert_equal([["nothing was changed"], nil, []], [login("n\n"), folder.tokens, account.registrations])
    end

    it "shows who asks for what before it goes on, without what a terminal acts on" do
      account.offered_scopes = ["read", "\e[2Jwrite"]
      login("n\n")

      assert_equal(
        <<~TEXT,
          calendar wants you to sign in at #{account.issuer}
          and to allow Lyre these scopes:
          - read
          - [2Jwrite
          Go on only if you know that address and agree.
          Go on? [y/N]
        TEXT
              "#{out.string.rstrip}\n"
      )
    end

    it "says when the server names no scopes" do
      login("n\n")

      assert_match(/^and doesn't say what Lyre may do then\.$/, out.string)
    end

    it "asks for the scopes that the server wants for the first request" do
      account.challenged_scope = "events.read"
      login("n\n")

      assert_match(/^- events\.read$/, out.string)
    end

    it "asks for the scopes of the settings" do
      login("n\n", scopes: %w[read write])

      assert_match(/^- read\n- write$/, out.string)
    end

    it "also signs in to a server that lets anybody connect" do
      open = McpTestServer.modern { |mcp| mcp }
      problems = login("n\n", url: open.url)
      open.stop

      assert_equal([["nothing was changed"], true], [problems, out.string.include?(open.url.delete_suffix("/mcp"))])
    end

    it "changes nothing when the address belongs to another sign-in" do
      problem, = login("y\n", -> (address) { account.approve(address).sub("state=", "state=x") })

      assert_equal(
        [true, nil],
        [problem.include?("could not be signed in to: Authorization callback `state`"), folder.tokens]
      )
    end

    it "says what the sign-in server answers to a refusal" do
      problem, = login("y\n", -> (address) { account.approve(address).sub(/code=[^&]*/, "error=access_denied") })

      assert_match(/access_denied/, problem)
    end
  end

  def paste_into_terminal
    PTY.open do |terminal, program|
      shown = +""
      screen = Thread.new { loop { shown << terminal.readpartial(4096) } }
      sign_in = folder.sign_in(server.url)
      command = Lyre::CLI::McpLogin.new(settings(server.url), [], sign_in, input: program, out: program)
      run = Thread.new { command.run }
      wait = -> (text) { Timeout.timeout(10) { sleep(0.01) until shown.include?(text) } }
      wait.call("Go on")
      terminal.write("y\r")
      wait.call("Address: ")
      terminal.write("#{yield(shown[%r{http\S+/authorize\S+}])}\r")
      run.value
      screen.kill.join
      [shown, folder.tokens]
    end
  end
end
