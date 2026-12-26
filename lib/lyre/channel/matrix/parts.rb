# frozen_string_literal: true

module Lyre::Channel::Matrix::Parts
  extend self

  MAX_BYTES = 6000
  PIECE = /.{1,1500}(?:\s|\z)|.{1,1500}/m
  FENCE = /\A {0,3}(`{3,}|~{3,})/

  def split(text)
    # @type var parts: Array[String]
    parts = []
    part = +""
    # @type var fence: String?
    fence = nil
    text.each_line.flat_map { |line| pieces(line) }.each do |piece|
      if part.bytesize + piece.bytesize > MAX_BYTES
        parts << close(part, fence)
        part = fence.to_s.dup
      end

      part << piece
      fence = fence_after(piece, fence)
    end

    [*parts, part]
  end

  private

  def pieces(line) = line.bytesize > MAX_BYTES ? line.gsub(PIECE).to_a : [line]

  def close(part, fence)
    fence ? "#{part.chomp}\n#{fence[FENCE]}\n" : part
  end

  def fence_after(piece, fence)
    marker = piece[FENCE, 1]
    return fence unless marker
    return piece unless fence

    closes = piece.strip == marker && marker.start_with?(fence[FENCE, 1].to_s)
    closes ? nil : fence
  end
end
