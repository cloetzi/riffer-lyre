# frozen_string_literal: true

require "test_helper"
require "support/assert_raises_with_message"
require "support/signed_in_folder"

describe Lyre::Mcp::Authorization do
  describe ".parameters" do
    {
      "a text" => "I am signed in",
      "a wrong escape" => "http://127.0.0.1:28467/callback?state=%",
      "an address without a query" => "http://127.0.0.1:28467/callback",
      "an address without a state" => "http://127.0.0.1:28467/callback?code=1",
      "the address to open" => "https://id.example/authorize?state=1&client_id=2"
    }.each do |name, text|
      it "finds nothing in #{name}" do
        assert_nil(Lyre::Mcp::Authorization.parameters(text))
      end
    end

    it "reads an address that the terminal has wrapped" do
      address = " http://127.0.0.1:28467/callback?code=a%2Fb&st\r\nate=1&iss=https%3A%2F%2Fid.example\n"

      assert_equal(
        {"code" => "a/b", "state" => "1", "iss" => "https://id.example"},
        Lyre::Mcp::Authorization.parameters(address)
      )
    end

    it "reads the address of a refusal" do
      assert_equal(
        {"error" => "access_denied", "state" => "1"},
        Lyre::Mcp::Authorization.parameters("http://127.0.0.1:28467/callback?error=access_denied&state=1")
      )
    end

    it "finds nothing in text in no known encoding" do
      assert_nil(Lyre::Mcp::Authorization.parameters("\xFF"))
    end
  end

  describe "with a sign-in server" do
    let(:folder) { SignedInFolder.new }
    let(:account) { folder.account }
    let(:server) { folder.run_server { |mcp| mcp } }
    let(:requests) { [] }

    after { folder.remove }

    def authorization(client: {}, agreed: true, **)
      allowed = -> (request) { (requests << [request.authorization_server, request.scopes]) && agreed }
      Lyre::Mcp::Authorization.new(url: server.url, client:, allowed:, **)
    end

    def refusal
      yield
    rescue MCP::Client::OAuth::Flow::AuthorizationError => e
      e.class.name.split("::").last
    end

    def scopes_asked(challenge, scopes)
      address = authorization.start(challenge, scopes)
      [requests.last.last, URI.decode_www_form(URI(address).query).to_h["scope"]]
    end

    describe "#start" do
      it "registers nowhere when the owner refuses" do
        refused = refusal { authorization(agreed: false).start({}, []) }

        assert_equal(
          ["AuthorizationRefusedError", [[account.issuer, []]], []],
          [refused, requests, account.registrations]
        )
      end

      it "gives up on a sign-in server that does not answer" do
        account.pause = 0.5

        assert_raises(MCP::Client::OAuth::Flow::AuthorizationError) {
          authorization(request_seconds: 0.05).start({}, [])
        }
      end

      it "reads the metadata where the refusal says that it is" do
        elsewhere = {"resource_metadata" => "https://elsewhere.example/metadata"}

        assert_raises_with_message(
          MCP::Client::OAuth::Flow::AuthorizationError,
          "WWW-Authenticate resource_metadata URL \"https://elsewhere.example/metadata\" is not on " \
            "the MCP server origin \"#{server.url}\"; refusing to fetch it."
        ) { authorization.start(elsewhere, []) }
      end

      it "asks for the scopes of the settings first" do
        account.offered_scopes = ["offered"]

        assert_equal([%w[a b], "a b"], scopes_asked({"scope" => "challenged"}, %w[a b]))
      end

      it "asks for the scopes of the refusal next" do
        account.offered_scopes = ["offered"]

        assert_equal([["challenged"], "challenged"], scopes_asked({"scope" => "challenged"}, []))
      end

      it "asks for the scopes that the server offers last" do
        account.offered_scopes = ["offered"]

        assert_equal([["offered"], "offered"], scopes_asked({}, []))
      end
    end

    describe "#finish" do
      def finish(authorization)
        answer = account.approve(authorization.start({}, []))
        authorization.finish(yield(Lyre::Mcp::Authorization.parameters(answer)))
      end

      {
        "another state" => {"state" => "other"},
        "another sign-in server" => {"iss" => "https://elsewhere.example"},
        "a refusal" => {"error" => "access_denied"}
      }.each do |name, change|
        it "gives no code to anybody after #{name}" do
          refused = refusal { finish(authorization) { |parameters| parameters.merge(change) } }

          assert_equal(["AuthorizationError", []], [refused, account.exchanges])
        end
      end

      it "gives the registered client and the tokens" do
        client, tokens = finish(authorization, &:itself)

        assert_equal(
          [["registered", account.issuer], account.tokens],
          [client.values_at("client_id", "issuer"), tokens.slice(*account.tokens.keys)]
        )
      end

      it "registers as a program on this machine that renews its tokens" do
        finish(authorization, &:itself)

        assert_equal(
          [["http://127.0.0.1:28467/callback"], %w[authorization_code refresh_token], "native"],
          account.registrations.first.values_at("redirect_uris", "grant_types", "application_type")
        )
      end

      it "uses a client that the owner has registered" do
        account.registers = false
        finish(authorization(client: {"client_id" => "lyre", "client_secret" => "hunter2"}), &:itself)

        assert_equal(["Basic #{["lyre:hunter2"].pack("m0")}"], account.exchanges.map(&:authorization))
      end
    end
  end
end
