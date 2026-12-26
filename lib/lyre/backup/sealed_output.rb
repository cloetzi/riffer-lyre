# frozen_string_literal: true

class Lyre::Backup::SealedOutput
  def initialize(out, block)
    @out = out
    @block = block
    @number = 0
    @waiting = "".b
  end

  def write(*texts)
    texts.sum do |text|
      @waiting << text.b
      write_block(last: false) while @waiting.bytesize > Lyre::Backup::Block::SIZE
      text.bytesize
    end
  end

  def finish = write_block(last: true)

  private

  def write_block(last:)
    content = @waiting.slice!(0, Lyre::Backup::Block::SIZE).to_s
    @out.write(@block.seal(@number, content, last:))
    @number += 1
  end
end
