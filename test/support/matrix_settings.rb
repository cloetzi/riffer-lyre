# frozen_string_literal: true

module MatrixSettings
  WRITTEN = {
    "homeserver" => "https://matrix.example.org",
    "user" => "@lyre:example.org",
    "allowed" => ["@owner:example.org"],
    "store_key" => ["LYRE_MATRIX_KEY"]
  }.freeze

  def self.channel = Lyre::Config::Channel.new(name: "matrix", **WRITTEN.transform_keys(&:to_sym))
end
