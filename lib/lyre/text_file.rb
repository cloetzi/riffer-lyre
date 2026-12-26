# frozen_string_literal: true

module Lyre::TextFile
  def self.read(path, label, required: true)
    text = File.read(path, encoding: Encoding::UTF_8)
    text.valid_encoding? ? [text, []] : [nil, ["#{label}: is not UTF-8 text"]]
  rescue Errno::ENOENT
    [nil, required ? ["#{label}: file is missing"] : []]
  rescue SystemCallError => e
    [nil, ["#{label}: cannot be read: #{SystemCallError.new(nil, e.errno).message}"]]
  end
end
