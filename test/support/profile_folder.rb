# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"

class ProfileFolder
  attr_reader :path

  def initialize(name: "example")
    @root = Dir.mktmpdir
    @path = File.join(@root, name)
    write("AGENTS.md", "Be kind.")
  end

  def write(relative_path, content)
    path = File.join(@path, relative_path)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  def write_settings(settings) = write(".riffer/settings.json", JSON.generate(settings))

  def write_skill(folder, name: folder, description: "Plans", body: "Steps")
    write("skills/#{folder}/SKILL.md", "---\nname: #{name}\ndescription: #{description}\n---\n#{body}")
  end

  def delete(relative_path) = FileUtils.rm(File.join(@path, relative_path))

  def remove = FileUtils.remove_entry(@root)
end
