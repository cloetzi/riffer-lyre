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
    with_actor(id) { |actor| texts.each { |text| post(actor, text, output) } }
    output.rest
  end

  def with_actor(id)
    folder.open_agent do |agent|
      conversation = folder.conversation(agent, id:, episodes: conversations.episodes(id), forgetting:)
      actor = Lyre::Actor.new(
        conversation,
        attachments: folder.attachments(id, conversations),
        background: folder.background,
        log: -> (_line) { },
        broken: -> (_problem) { }
      )
      begin
        yield(actor)
      ensure
        actor.close
      end
    end
  end

  def post(actor, text, output, source: "owner")
    actor.post(OwnerPrompt.build(text, ref: nil, source:), output)
    output.wait_until_finished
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
