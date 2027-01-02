# frozen_string_literal: true

class Lyre::Mcp::AskingServer
  NOBODY = -> (_text, _tool, _seconds) { :unattended }

  ANSWERS = {
    refused: "The owner did not allow this call, so the tool was not called. " \
      "Don't call it again unless they ask for it.",
    timed_out: "The owner did not answer whether to allow this call, so the tool was not called. " \
      "Don't call it again unless they ask for it.",
    overtaken: "The owner wrote something before they were asked whether to allow this call, so the tool was not " \
      "called. Read their message first. Call the tool again only if it still fits what they want.",
    unattended: "This tool needs the owner's approval, and nobody can give it here. It was not called."
  }.freeze

  def initialize(server, identifier:, patterns:, seconds:, approve:)
    @server = server
    @identifier = identifier
    @patterns = patterns
    @seconds = seconds
    @approve = approve
  end

  def call_tool(name, arguments, &)
    tool = Lyre::Mcp::AskedTool.new(identifier: @identifier, server: @server.name, name:, patterns: @patterns)
    outcome = @approve.call(Lyre::Mcp::ApprovalQuestion.of(@server.name, name, arguments), tool, @seconds)
    case outcome
    when :allowed
      @server.call_tool(name, arguments, &)
    when :stopped
      nil
    else
      {"content" => [{"type" => "text", "text" => ANSWERS.fetch(outcome)}], "isError" => true}
    end
  end
end
