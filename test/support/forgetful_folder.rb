# frozen_string_literal: true

require "support/conversation_folder"
require "support/owner_prompt"
require "support/recorded_output"

class ForgetfulFolder
  attr_reader :folder, :conversations, :forgetting

  def initialize
    @folder = ConversationFolder.new
    @conversations = folder.kept_conversations
    @forgetting = folder.forgetting(conversations)
  end

  def talk(id, *texts)
    output = RecordedOutput.new
    folder.open_agent do |agent|
      episodes = conversations.episodes(id)
      conversation = folder.conversation(agent, id:, episodes:, forgetting:)
      texts.each { |text| conversation.turn([OwnerPrompt.build(text, ref: nil)], output, stopped: -> { false }) }
      yield(conversation) if block_given?
    end

    output.rest
  end

  def learn(file, text, episode: "a", source: "model")
    edit = Lyre::State::Learned::Edit.new(file:, before: nil, after: text)
    folder.learned.change([edit], source:, episode:, max_chars: 10_000)
  end

  def write(name, *lines)
    path = File.join(folder.dir, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, lines.map { |line| "#{JSON.generate(line)}\n" }.join)
    path
  end

  def read(name) = Lyre::State::Lines.read(File.join(folder.dir, name)).to_a

  def files_with(text)
    names = Dir.glob("**/*", File::FNM_DOTMATCH, base: folder.dir)
    names.select { |name| name.include?(text) || holds?(File.join(folder.dir, name), text) }
  end

  def remove = folder.remove

  private

  def holds?(path, text) = File.file?(path) && File.read(path).include?(text)
end
