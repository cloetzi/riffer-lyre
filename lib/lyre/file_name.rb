# frozen_string_literal: true

module Lyre::FileName
  extend self

  LONGEST = 60
  LONGEST_ENDING = 12
  UNNAMED = "file"
  UNSAFE = /[^[:alnum:]\p{M}._-]+/

  def safe(name)
    last = name.scrub("_").unicode_normalize(:nfc).split(%r{[/\\]}).last.to_s
    plain = last.gsub(UNSAFE, "_").sub(/\A[._-]+/, "")
    return UNNAMED if plain.empty?

    stem, ending = parts(plain)
    "#{stem[0, LONGEST - ending.length]}#{ending}"
  end

  def numbered(name, number)
    return name if number == 1

    stem, ending = parts(name)
    "#{stem}-#{number}#{ending}"
  end

  private

  def parts(name)
    ending = File.extname(name)
    ending.length > LONGEST_ENDING ? [name, ""] : [name.delete_suffix(ending), ending]
  end
end
