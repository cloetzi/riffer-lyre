# frozen_string_literal: true

require "test_helper"

describe Lyre::Mcp::Grant do
  let(:grant) { Lyre::Mcp::Grant.new(tokens: {"access_token" => "old"}, client_information: {}, seconds: 3) }

  it "gives the tokens that were saved last" do
    before = grant.tokens
    grant.save_tokens({"access_token" => "new"})

    assert_equal([{"access_token" => "old"}, {"access_token" => "new"}], [before, grant.tokens])
  end

  it "limits the time of each request" do
    http = Faraday.new
    grant.http_client_customizer.call(http)

    assert_equal(3, http.options.timeout)
  end
end
