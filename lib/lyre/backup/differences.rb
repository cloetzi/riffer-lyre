# frozen_string_literal: true

module Lyre::Backup::Differences
  extend self

  def between(one, other)
    names = Lyre::Backup::FolderCopy.files(one) | Lyre::Backup::FolderCopy.files(other)
    names.sort.reject { |name| content(one, name) == content(other, name) }
  end

  private

  def content(folder, name)
    path = File.join(folder, name)
    File.binread(path) if File.exist?(path)
  end
end
