# frozen_string_literal: true

class Lyre::Backup::SealedInput
  def initialize(input, block)
    @input = input
    @block = block
    @number = 0
    @content = "".b
    @next = read_sealed.to_s
  end

  def read(size)
    @content << open_block while @content.bytesize < size && @next
    raise Lyre::Backup::Unreadable, "it ends too early" if @content.bytesize < size

    @content.slice!(0, size).to_s
  end

  def line(max)
    @content << open_block until @content.include?("\n") || @content.bytesize > max || @next.nil?
    ending = @content.index("\n")
    raise Lyre::Backup::Unreadable, "it has a line without an end" unless ending && ending <= max

    @content.slice!(0, ending + 1).to_s.chomp
  end

  def finished?
    @content << open_block while @content.empty? && @next
    @content.empty?
  end

  private

  def open_block
    sealed = @next.to_s
    @next = read_sealed
    content = @block.open(@number, sealed, last: @next.nil?)
    @number += 1
    content
  end

  def read_sealed = @input.read(Lyre::Backup::Block::SEALED_SIZE)
end
