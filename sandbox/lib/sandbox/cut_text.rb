# frozen_string_literal: true

class Sandbox::CutText
  LIMIT = 16_000

  def self.of(text)
    cut = new
    cut << text
    cut.to_s
  end

  def initialize
    @kept = String.new(encoding: Encoding::BINARY)
    @size = 0
  end

  def <<(bytes)
    @kept << bytes.byteslice(0, LIMIT - @kept.bytesize).to_s.b
    @size += bytes.bytesize
    self
  end

  def to_s
    text = @kept.dup.force_encoding(Encoding::UTF_8).scrub
    return text if @size <= LIMIT

    "#{text}\n[Cut: these are the first #{LIMIT} of #{@size} bytes.]"
  end
end
