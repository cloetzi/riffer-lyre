# frozen_string_literal: true

require "stringio"

module SealedBackup
  SECRET = "hunter2"

  def self.write(*texts, secret: SECRET)
    out = StringIO.new("".b)
    sealed = Lyre::Backup::Start.write(out, secret, state: 2, fingerprint: "abc")
    sealed.write(*texts)
    sealed.finish
    out.string
  end

  def self.open(bytes, secret: SECRET)
    input = StringIO.new(bytes)
    Lyre::Backup::Start.read(input).open(input, secret)
  end

  def self.problem
    yield
    nil
  rescue Lyre::Backup::Unreadable => e
    e.message
  end
end
