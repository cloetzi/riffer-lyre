# frozen_string_literal: true

class Lyre::Profile
  SETTINGS = "settings.json"
  SHARED = "_shared"

  # @dynamic path, name
  attr_reader :path, :name

  def initialize(folder)
    @path = File.absolute_path(folder).force_encoding(Encoding::UTF_8)
    @name = File.basename(@path)
    freeze
  end

  def persona_path = File.join(@path, "AGENTS.md")

  def skills_dir = File.join(@path, "skills")

  def settings_path = File.join(@path, settings_file)

  def settings_label = File.join(@name, settings_file)

  def shared_dir = File.join(File.dirname(@path), SHARED)

  def shared_settings_path = File.join(shared_dir, SETTINGS)

  def shared_settings_label = File.join(SHARED, SETTINGS)

  private

  def settings_file = File.join(".riffer", SETTINGS)
end
