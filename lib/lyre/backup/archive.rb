# frozen_string_literal: true

require "json"

module Lyre::Backup::Archive
  extend self

  def write(folder, out)
    Lyre::Backup::FolderCopy.files(folder).each do |name|
      File.open(File.join(folder, name), "rb") do |file|
        out.write("#{JSON.generate({type: "file", path: name, size: file.size})}\n")
        IO.copy_stream(file, out)
      end
    end
  end
end
