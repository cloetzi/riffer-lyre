# frozen_string_literal: true

module Lyre::Extensions::SendFile
  TOOL_NAME = "send_file"
  DESCRIPTION = "Sends a file from the workspace of #{Lyre::Extensions::RubyEval::TOOL_NAME} to the owner, in this " \
    "chat. Use it when they want a file, such as a cleaned table, and not for an answer that fits in a message. " \
    "Write the file with #{Lyre::Extensions::RubyEval::TOOL_NAME} first. It can have 20 MB."
    .freeze
  PATH = "The path of the file in the workspace, such as \"hikes.csv\""
  TEXT = "A short line to show with the file. Leave it out when the file speaks for itself"

  def self.load(_profile, _settings)
    loaded = Lyre::Extensions::Loaded.new({}) do |_mcp, episode|
      sending = episode&.chat&.sending
      call(sending) if sending
    end

    [loaded, []]
  end

  def self.call(sending)
    Riffer::Rig.extension("send_file") do |rig|
      rig.tool(tool(sending))
    end
  end

  def self.tool(sending)
    tool = Class.new(Riffer::Tool)
    tool.identifier(TOOL_NAME)
    tool.description(DESCRIPTION)
    tool.timeout(Lyre::Extensions::RubyEval::CALL_SECONDS)
    tool.params do
      required(:path, :string, description: PATH)
      optional(:text, :string, description: TEXT)
    end

    tool.define_method(:call) do |context:, path:, text: nil, **|
      # @type var context: Riffer::Agent::Context | String
      # @type var path: String
      # @type var text: String?
      # @type var cancel_flag: Riffer::Rig::Runtime::CancelFlag
      # riffer lets a "context" argument from the model replace the agent's own context, and with it the
      # cancel flag: https://github.com/cloetzi/riffer-lyre/issues/28
      next Riffer::Tools::Response.error(Lyre::Mcp::Tool::CONTEXT_REFUSAL) unless context.is_a?(Riffer::Agent::Context)

      cancel_flag = context[:cancel_flag]
      bytes = sending.read.call(path, -> { cancel_flag.set? })
      next Lyre::Extensions::RubyEval.response(bytes) unless bytes.is_a?(String)

      filename = Lyre::FileName.safe(path)
      sending.deliver.call(bytes, filename, text.to_s.strip)
      Riffer::Tools::Response.text("The owner gets the file as \"#{filename}\", #{bytes.bytesize} bytes.")
    end

    tool
  end

  private_class_method :tool
end
