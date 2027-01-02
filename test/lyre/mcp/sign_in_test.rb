# frozen_string_literal: true

require "test_helper"
require "support/signed_in_folder"

describe Lyre::Mcp::SignIn do
  let(:folder) { SignedInFolder.new }
  let(:account) { folder.account }
  let(:server) { folder.run_server { |mcp| mcp } }
  let(:sign_in) { folder.sign_in(server.url) }
  let(:asked) { Queue.new }
  let(:go_on) { Queue.new }

  after { folder.remove }

  def renew(stale = account.access, signed_in: sign_in)
    signed_in.renew(stale, nil)
    signed_in.access_token
  rescue Lyre::Mcp::SignIn::Needed, Lyre::Mcp::SignIn::NotRenewed => e
    e.message
  end

  def answer(status, body) = -> { [status, {"content-type" => "application/json"}, [body]] }

  def hold_renewal
    account.answer = lambda do
      asked << true
      go_on.pop
    end
  end

  describe "#access_token" do
    it "is nothing without a saved sign-in" do
      assert_nil(sign_in.access_token)
    end

    it "is nothing when the sign-in is for another address" do
      folder.write(server)

      assert_nil(folder.sign_in("#{server.url}/other").access_token)
    end

    it "is nothing when the sign-in is for another client" do
      folder.write(server, client_id: "old")

      assert_nil(folder.sign_in(server.url, client_id: "new").access_token)
    end

    [nil, " ", 42].each do |token|
      it "is nothing when the saved token is #{token.inspect}" do
        folder.write(server, tokens: {"access_token" => token})

        assert_nil(sign_in.access_token)
      end
    end

    it "is the saved token, also when it was saved later" do
      sign_in.access_token
      folder.write(server)

      assert_equal(account.access, sign_in.access_token)
    end
  end

  describe "#secrets" do
    it "has the tokens and the secret of a registered client, before and after a renewal" do
      folder.write(server, client: {"client_id" => "registered", "client_secret" => "client-hunter2"})
      old = [sign_in.access_token, account.refresh]
      renew

      assert_equal(
        ["client-hunter2", *old, account.access, account.refresh].sort,
        sign_in.secrets.sort
      )
    end

    it "forgets the oldest ones" do
      4.times do |number|
        folder.write(server, tokens: {"access_token" => "a#{number}", "refresh_token" => "r#{number}"})
        sign_in.access_token
      end

      assert_equal(%w[a1 r1 a2 r2 a3 r3], sign_in.secrets)
    end
  end

  describe "#save" do
    it "signs in with the registered client" do
      sign_in.save({"client_id" => "registered", "client_secret" => "hunter2"}, {"access_token" => "new"})

      assert_equal(
        ["new", {"client_id" => "registered", "client_secret" => "hunter2"}],
        [sign_in.access_token, folder.saved.read("calendar")["client"]]
      )
    end

    it "leaves a secret out that the settings name" do
      signed_in = folder.sign_in(server.url, client_id: "lyre", client_secret: "hunter2")
      signed_in.save({**signed_in.client, "issuer" => account.issuer}, {"access_token" => "new"})

      assert_equal(
        ["new", {"client_id" => "lyre", "issuer" => account.issuer}],
        [signed_in.access_token, folder.saved.read("calendar")["client"]]
      )
    end
  end

  describe "#forget" do
    it "deletes the tokens and the client" do
      folder.write(server)
      sign_in.forget

      assert_empty(folder.saved.read("calendar"))
    end
  end

  describe "#renew" do
    it "keeps the sign-in when the sign-in server can't answer now" do
      folder.write(server)
      account.answer = answer(503, "")

      assert_equal(
        ["its sign-in could not be renewed: Token endpoint returned status 503.", account.tokens],
        [renew, folder.tokens]
      )
    end

    it "says so when the sign-in can't be saved, before the refresh token is used" do
      folder.write(server)
      text = folder.hold_writes { renew }

      assert_equal(
        ["its sign-in could not be saved: #{Errno::ETIMEDOUT.new.message} - another command holds", 0],
        [text[/\A.* holds/], account.renewals.size]
      )
    end

    it "finishes when the caller is stopped, because the old refresh token is used up" do
      folder.write(server)
      hold_renewal
      caller = Thread.new { renew }
      asked.pop
      caller.kill.join
      account.answer = nil
      go_on.close
      sign_in.close(5)

      assert_equal([account.access, 1], [sign_in.access_token, account.renewals.size])
    end

    it "asks for nothing when the token is another one meanwhile" do
      folder.write(server)

      assert_equal([account.access, 0], [renew("older"), account.renewals.size])
    end

    it "needs a sign-in when there is no refresh token" do
      folder.write(server, tokens: {"access_token" => "old"})

      assert_equal([SignedInFolder::NEEDED, nil], [renew("old"), folder.tokens])
    end

    [
      [400, "{\"error\": \"invalid_client\"}"],
      [401, ""],
      [403, "{\"error\": \"invalid_grant\"}"]
    ].each do |status, body|
      it "needs a sign-in when the refresh token is refused with #{status} #{body}" do
        folder.write(server)
        account.answer = answer(status, body)

        assert_equal([SignedInFolder::NEEDED, nil], [renew, folder.tokens])
      end
    end

    it "saves the new tokens with everything else that was saved" do
      folder.write(server)
      token = renew

      assert_equal(
        [account.access, account.tokens, SignedInFolder::CLIENT],
        [token, folder.tokens.slice(*account.tokens.keys), folder.saved.read("calendar")["client"]]
      )
    end

    it "signs in as the client in the settings" do
      folder.write(server, client_id: "lyre", client: {})
      renew(signed_in: folder.sign_in(server.url, client_id: "lyre", client_secret: "client-hunter2"))

      assert_equal("Basic #{["lyre:client-hunter2"].pack("m0")}", account.renewals.first.authorization)
    end

    it "renews once for two callers" do
      folder.write(server)
      stale = account.access
      tokens = Array.new(2) { Thread.new { renew(stale) } }.map(&:value)

      assert_equal([[account.access] * 2, 1], [tokens, account.renewals.size])
    end
  end

  describe "#close" do
    it "does nothing when nothing is being renewed" do
      assert_nil(sign_in.close(5))
    end

    it "does not fail when the renewal fails" do
      folder.write(server)
      hold_renewal
      caller = Thread.new { renew }
      asked.pop
      account.answer = answer(503, "")
      closing = Thread.new { sign_in.close(5) }
      go_on.close

      assert_nil(closing.value)
      caller.join
    end
  end
end
