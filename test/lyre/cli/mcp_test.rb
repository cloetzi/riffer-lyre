# frozen_string_literal: true

require "test_helper"
require "stringio"
require "support/profile_folder"
require "support/signed_in_folder"
require "support/typing_owner"

describe Lyre::CLI::Mcp do
  let(:folder) { SignedInFolder.new }
  let(:account) { folder.account }
  let(:server) { folder.run_server { |mcp| mcp } }
  let(:profile_folder) { ProfileFolder.new }
  let(:profile) { Lyre::Profile.new(profile_folder.path) }
  let(:state_dir) { Dir.mktmpdir }
  let(:out) { StringIO.new }
  let(:err) { StringIO.new }
  let(:streams) { {out:, err:, env: {}} }

  before do
    signed_in = {"url" => server.url, "insecure_http" => true, "oauth" => {}}
    keyed = {"url" => "https://notes.example/mcp"}
    write_servers("calendar" => signed_in, "mail" => signed_in, "notes" => keyed)
  end

  after do
    [folder, profile_folder].each(&:remove)
    FileUtils.remove_entry(state_dir)
  end

  def write_servers(servers)
    profile_folder.write_settings("model" => "mock/model", "mcp" => {"servers" => servers})
  end

  def with_state(&) = Lyre::State.open(state_dir, profile:, &)

  def sign_in(name)
    entry = {"url" => server.url, "client_id" => nil, "client" => {}, "tokens" => account.tokens}
    with_state { |state| state.sign_ins.change(name) { entry } }
  end

  def saved(name) = with_state { |state| state.sign_ins.read(name) }

  describe ".list" do
    it "says what is wrong with the settings" do
      write_servers("calendar" => {"oauth" => {}})

      assert_equal([1, ""], [Lyre::CLI::Mcp.list(profile, state_dir, **streams), out.string])
    end

    it "says when no server needs a sign-in" do
      with_state(&:itself)
      write_servers({})
      Lyre::CLI::Mcp.list(profile, state_dir, **streams)

      assert_equal("No MCP server in the settings has \"oauth\", so none needs a sign-in.\n", out.string)
    end

    it "names the servers that need a sign-in and says whether they have one" do
      sign_in("calendar")
      status = Lyre::CLI::Mcp.list(profile, state_dir, **streams)

      assert_equal([0, "calendar: signed in\nmail: not signed in\n"], [status, out.string])
    end
  end

  describe ".login" do
    def login(*answers, name: "calendar", input: TypingOwner.new(out, answers))
      Lyre::CLI::Mcp.login(profile, state_dir, name, input:, **streams)
    end

    before { with_state(&:itself) }

    it "refuses a server without a sign-in" do
      assert_equal(
        [1, "no MCP server \"notes\" with \"oauth\" is in the settings\n"],
        [login(name: "notes"), err.string]
      )
    end

    it "returns 130 on Ctrl-C" do
      assert_equal(130, login(-> (_address) { raise Interrupt }))
    end

    it "says when the sign-in can't be saved" do
      status = login(
        "y\n",
        lambda { |address|
          FileUtils.rm_r(File.join(state_dir, "runtime/mcp-tokens"))
          account.approve(address)
        }
      )

      assert_equal([1, true], [status, err.string.start_with?("the sign-ins cannot be read or changed: ")])
    end

    it "saves the sign-in of that server while another Lyre uses the state folder" do
      status = with_state { login("y\n", -> (address) { account.approve(address) }) }

      assert_equal(
        [0, account.access, {}],
        [status, saved("calendar").dig("tokens", "access_token"), saved("mail")]
      )
    end

    it "asks for the scopes of the settings" do
      oauth = {"scopes" => ["events.read"]}
      write_servers("calendar" => {"url" => server.url, "insecure_http" => true, "oauth" => oauth})
      login("n\n")

      assert_match(/^- events\.read$/, out.string)
    end
  end

  describe ".logout" do
    it "deletes the sign-in of that server only" do
      %w[calendar mail].each { |name| sign_in(name) }
      status = Lyre::CLI::Mcp.logout(profile, state_dir, "calendar", **streams)

      assert_equal(
        [0, "Lyre has no sign-in to calendar any more.\n", {}, account.tokens],
        [status, out.string, saved("calendar"), saved("mail")["tokens"]]
      )
    end
  end
end
