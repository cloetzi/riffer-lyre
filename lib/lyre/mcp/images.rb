# frozen_string_literal: true

# A riffer tool result holds only text, so the images wait here for the next request to the model:
# https://github.com/cloetzi/riffer-lyre/issues/210
class Lyre::Mcp::Images
  def initialize
    @mutex = Mutex.new
    # @type var waiting: Array[[String, Riffer::Messages::User::FilePart]]
    waiting = []
    @waiting = waiting
  end

  def add(tool, file)
    @mutex.synchronize do
      room = @waiting.size < Lyre::Attachments::MOST
      @waiting << [tool, file] if room
      room
    end
  end

  def take
    taken = @mutex.synchronize { @waiting.shift(@waiting.size) }
    return if taken.empty?

    tools = taken.map(&:first).tally.map { |tool, count| "#{tool} (#{count})" }.join(", ")
    Riffer::Messages::User.new(
      "[Images that tools returned, in this order: #{tools}. The owner did not send them.]",
      files: taken.map(&:last)
    )
  end

  def clear
    @mutex.synchronize { @waiting.clear }
    nil
  end
end
