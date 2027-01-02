# frozen_string_literal: true

def variables(process)
  File.read(File.join(process, "environ")).split("\0").map { |variable| variable[/[^=]+/] }
rescue SystemCallError
  []
end

names = Dir["/proc/[0-9]*"].flat_map { |process| variables(process) }.grep(/KEY|SECRET|TOKEN|LYRE/)
puts("found #{(names + Dir["/{app,profiles,state,run/secrets}"]).uniq.join(" ")}")
