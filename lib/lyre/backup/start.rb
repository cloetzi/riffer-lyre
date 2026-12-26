# frozen_string_literal: true

require "json"
require "openssl"

class Lyre::Backup::Start
  FORMAT = "lyre-backup"
  VERSION = 1
  LONGEST = 4096
  OTHER = "it is not a backup of Lyre"

  def self.write(out, secret, state:, fingerprint:)
    salt = OpenSSL::Random.random_bytes(Lyre::Backup::Keys::SALT_BYTES)
    keys = Lyre::Backup::Keys.new(secret, salt:)
    fields = {
      format: FORMAT,
      version: VERSION,
      lyre: Lyre::VERSION,
      state:,
      fingerprint:,
      salt: salt.unpack1("H*"),
      check: keys.check
    }
    line = "#{JSON.generate(fields)}\n"
    out.write(line)
    Lyre::Backup::SealedOutput.new(out, Lyre::Backup::Block.new(keys.encryption, line))
  end

  def self.read(input)
    line = input.gets("\n", LONGEST).to_s
    fields = JSON.parse(line)
    raise Lyre::Backup::Unreadable, OTHER unless fields.is_a?(Hash) && fields["format"] == FORMAT

    version = fields.fetch("version")
    if version != VERSION
      raise Lyre::Backup::Unreadable, "it has the format #{version}, and this Lyre knows only #{VERSION}"
    end

    new(line, fields)
  rescue JSON::ParserError
    raise Lyre::Backup::Unreadable, OTHER, cause: nil
  end

  private_class_method :new

  # @dynamic lyre, state, fingerprint
  attr_reader :lyre, :state, :fingerprint

  def initialize(line, fields)
    @line = line
    @lyre = fields.fetch("lyre")
    @state = fields.fetch("state")
    @fingerprint = fields.fetch("fingerprint")
    @salt = [fields.fetch("salt")].pack("H*")
    @check = fields.fetch("check")
    freeze
  end

  def open(input, secret)
    keys = Lyre::Backup::Keys.new(secret, salt: @salt)
    raise Lyre::Backup::Unreadable, "the key is not the one it was made with" unless keys.check == @check

    Lyre::Backup::SealedInput.new(input, Lyre::Backup::Block.new(keys.encryption, @line))
  end
end
