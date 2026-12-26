# frozen_string_literal: true

require "openssl"

class Lyre::Backup::Block
  CIPHER = "aes-256-gcm"
  SIZE = 64 * 1024
  TAG_SIZE = 16
  SEALED_SIZE = SIZE + TAG_SIZE

  def initialize(key, start)
    @key = key
    @start = start
    freeze
  end

  def seal(number, content, last:)
    cipher = OpenSSL::Cipher.new(CIPHER).encrypt
    prepare(cipher, number, last)
    sealed = content.empty? ? "" : cipher.update(content)
    sealed + cipher.final + cipher.auth_tag(TAG_SIZE)
  end

  def open(number, sealed, last:)
    size = sealed.bytesize - TAG_SIZE
    raise Lyre::Backup::Unreadable, "it is cut off" if size.negative?

    cipher = OpenSSL::Cipher.new(CIPHER).decrypt
    prepare(cipher, number, last, tag: sealed.byteslice(size, TAG_SIZE))
    content = size.zero? ? "" : cipher.update(sealed.byteslice(0, size).to_s)
    content + cipher.final
  rescue OpenSSL::Cipher::CipherError
    raise Lyre::Backup::Unreadable, "it was changed or cut off", cause: nil
  end

  private

  def prepare(cipher, number, last, tag: nil)
    cipher.key = @key
    cipher.iv = [number >> 32, number & 0xffffffff, last ? 1 : 0].pack("N3")
    cipher.auth_tag = tag if tag
    cipher.auth_data = @start
  end
end
