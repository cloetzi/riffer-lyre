# frozen_string_literal: true

require "openssl"

class Lyre::Backup::Keys
  SALT_BYTES = 16
  KEY_BYTES = 32
  COST = 16_384
  BLOCK_SIZE = 8
  PARALLEL = 5

  # @dynamic encryption, check
  attr_reader :encryption, :check

  def initialize(secret, salt:)
    derived = OpenSSL::KDF.scrypt(secret, salt:, N: COST, r: BLOCK_SIZE, p: PARALLEL, length: KEY_BYTES * 2)
    @encryption = derived.byteslice(0, KEY_BYTES).to_s
    @check = OpenSSL::Digest::SHA256.hexdigest(derived.byteslice(KEY_BYTES, KEY_BYTES).to_s)
    freeze
  end
end
