# frozen_string_literal: true

require "find"

KERNEL_FOLDERS = %w[/proc /sys].freeze

paths = Find.find("/").select do |path|
  Find.prune if KERNEL_FOLDERS.include?(path)
  !File.symlink?(path) && (File.file?(path) || File.directory?(path)) && File.writable?(path)
end

puts(paths)
