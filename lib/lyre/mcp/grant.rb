# frozen_string_literal: true

class Lyre::Mcp::Grant
  # @dynamic tokens, client_information
  attr_reader :tokens, :client_information

  def initialize(tokens:, client_information:, seconds:)
    @tokens = tokens
    @client_information = client_information
    @seconds = seconds
  end

  def save_tokens(tokens)
    @tokens = tokens
  end

  def http_client_customizer = -> (http) { http.options.timeout = @seconds }
end
