# frozen_string_literal: true

Gem::Specification.new do |spec|
  spec.name = "riffer-lyre"
  spec.version = File.read("#{__dir__}/lib/lyre/version.rb")[/VERSION = "(.+)"/, 1]
  spec.authors = ["Claude Vessaz"]

  spec.summary = "A personal chat agent built on riffer and riffer-rig."
  spec.homepage = "https://github.com/cloetzi/riffer-lyre"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 4.1.0.dev"
  spec.metadata["rubygems_mfa_required"] = "true"
  spec.metadata["source_code_uri"] = spec.homepage

  spec.files = Dir["exe/*", "lib/**/*.{rb,md}", "sig/**/*.rbs", "README.md", "LICENSE"]
  spec.bindir = "exe"
  spec.executables = ["lyre"]
  spec.require_paths = ["lib"]

  spec.add_dependency("fugit", "~> 1.14")
  spec.add_dependency("mcp", "~> 1.15")
  spec.add_dependency("openai", "~> 1.20")
  spec.add_dependency("riffer-rig", "~> 0.23.0")
  spec.add_dependency("zeitwerk", "~> 2.8")
end
