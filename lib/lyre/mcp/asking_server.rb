# frozen_string_literal: true

class Lyre::Mcp::AskingServer
  NOBODY = -> (_text, _tool, _seconds) { :unattended }

  ANSWERS = {
    refused: "The owner did not allow this call, so the tool was not called. " \
      "Don't call it again unless they ask for it.",
    timed_out: "The owner did not answer whether to allow this call, so the tool was not called. " \
      "Don't call it again unless they ask for it.",
    unattended: "This tool needs the owner's approval, and nobody can give it here. It was not called."
  }.freeze

  def initialize(server, identifier:, seconds:, approve:)
    @server = server
    @identifier = identifier
    @seconds = seconds
    @approve = approve
  end

  def call_tool(name, arguments, &)
    outcome = @approve.call(Lyre::Mcp::ApprovalQuestion.of(@server.name, name, arguments), @identifier, @seconds)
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
