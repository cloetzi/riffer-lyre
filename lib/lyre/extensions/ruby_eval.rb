# frozen_string_literal: true

require "digest"

module Lyre::Extensions::RubyEval
  TOOL_NAME = "ruby_eval"
  DESCRIPTION = "Runs Ruby 4.1 code and gives what it printed and the value of its last expression. " \
    "Use it to calculate and to work with data and files. Variables, methods and files last from call to call " \
    "in this conversation. It has the standard library and the gems csv, bigdecimal and matrix, each after a " \
    "`require`, and no other gem. There is no network. A call may take 30 seconds, and a large result is cut, " \
    "so print only what you need."
  CODE = "The Ruby code to run"
  CALL_SECONDS = Lyre::Sandbox::CONNECT_SECONDS + Lyre::Sandbox::TURN_SECONDS + Lyre::Sandbox::RUN_SECONDS + 5
  CANCELLED = "The call was cancelled."
  NOTHING_PRINTED = "[It printed nothing.]"
  LOST = "[This ended the Ruby process, so all variables and methods are gone. The files are still there.]"
  NO_VALUES = "[It started without variables and methods of earlier calls. The files are still there.]"
  NO_FILES = "[It started in an empty workspace, without variables, methods and files of earlier calls.]"

  def self.load(_profile, settings)
    address = settings.dig("sandbox", "address")
    loaded = Lyre::Extensions::Loaded.new({}) do |_mcp, episode|
      chat = episode&.chat
      call(Lyre::Sandbox.new(address), workspace(chat.conversation)) if address && chat
    end

    [loaded, []]
  end

  def self.call(sandbox, workspace)
    Riffer::Rig.extension("ruby_eval") do |rig|
      rig.tool(tool(sandbox, workspace))
    end
  end

  def self.workspace(conversation) = Digest::SHA256.hexdigest(conversation)

  private_class_method :workspace

  def self.tool(sandbox, workspace)
    tool = Class.new(Riffer::Tool)
    tool.identifier(TOOL_NAME)
    tool.description(DESCRIPTION)
    tool.timeout(CALL_SECONDS)
    tool.params { required(:code, :string, description: CODE) }
    tool.define_method(:call) do |context:, code:, **|
      # @type var context: Riffer::Agent::Context | String
      # @type var code: String
      # @type var cancel_flag: Riffer::Rig::Runtime::CancelFlag
      # riffer lets a "context" argument from the model replace the agent's own context, and with it the
      # cancel flag: https://github.com/cloetzi/riffer-lyre/issues/28
      next Riffer::Tools::Response.error(Lyre::Mcp::Tool::CONTEXT_REFUSAL) unless context.is_a?(Riffer::Agent::Context)

      cancel_flag = context[:cancel_flag]
      next Riffer::Tools::Response.error(CANCELLED, type: :cancelled) if cancel_flag.set?

      Lyre::Extensions::RubyEval.response(sandbox.run(workspace, code) { cancel_flag.set? })
    end

    tool
  end

  private_class_method :tool

  def self.response(result)
    case result
    when nil
      Riffer::Tools::Response.error(CANCELLED, type: :cancelled)
    when Lyre::Sandbox::Failed
      Riffer::Tools::Response.error(result.reason)
    else
      text = text(result)
      result.error ? Riffer::Tools::Response.error(text) : Riffer::Tools::Response.text(text)
    end
  end

  def self.text(ran)
    [
      (NO_FILES if ran.new_folder),
      (NO_VALUES if ran.new_values && !ran.new_folder),
      ran.output.empty? ? NOTHING_PRINTED : ran.output.chomp,
      ran.error || "=> #{ran.value}",
      (LOST if ran.lost)
    ].compact.join("\n")
  end

  private_class_method :text
end
