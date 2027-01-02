# frozen_string_literal: true

require "fileutils"
require "rake/testtask"
require "rbconfig"
require "rubocop/rake_task"
require "tmpdir"

GEMSPEC = "riffer-lyre.gemspec"

requested_tests = ENV.delete("TEST")&.split(",")
whole_suite = requested_tests.nil? && !ENV.key?("TESTOPTS")

Rake::TestTask.new(:test) do |t|
  t.libs << "test" << "lib" << "sandbox/lib"
  t.test_files = FileList[*(requested_tests || ["test/**/*_test.rb", "sandbox/test/**/*_test.rb"])]
  t.ruby_opts << "-rsupport/coverage" if whole_suite
  t.warning = false
end

RuboCop::RakeTask.new(:lint) do |t|
  t.options = ["--ignore-parent-exclusion", *ENV.fetch("RUBOCOP_OPTS", "").split]
end

desc("Install the gem signatures rbs_collection.lock.yaml locks, writing the lockfile if there is none")
task(:setup) do
  sh("rbs collection install")
end

def read_files(pattern)
  Dir[pattern].to_h { |path| [path, File.read(path)] }
end

namespace(:rbs) do
  desc("Fail if rbs_collection.lock.yaml is out of date with rbs_collection.yaml or Gemfile.lock")
  task(:collection_check) do
    before = File.read("rbs_collection.lock.yaml")
    sh("rbs collection update", verbose: false)
    next if File.read("rbs_collection.lock.yaml") == before

    File.write("rbs_collection.lock.yaml", before)
    abort("rbs_collection.lock.yaml is out of date; run `bundle exec rbs collection update` and commit the result")
  end

  desc("Fail if a sig/ file has no lib/ counterpart (a file or a Zeitwerk namespace directory)")
  task(:lint_stale) do
    stale = (Dir["{,sandbox/}sig/**/*.rbs"] - Dir["{,sandbox/}sig/_private/**/*.rbs"]).reject do |file|
      lib_path = file.sub("sig/", "lib/").delete_suffix(".rbs")
      File.exist?("#{lib_path}.rb") || Dir.exist?(lib_path)
    end

    abort("sig/ files without a lib/ counterpart: #{stale.join(", ")}") unless stale.empty?
  end

  desc("Fail if a type annotation is written in lib/, where rubyfmt would move it")
  task(:lint_inline) do
    require_relative "rakelib/sig_check"

    offences = SigCheck.inline_annotations(read_files("{,sandbox/}lib/**/*.rb"))
    abort(offences.join("\n")) unless offences.empty?
  end

  desc("Fail if a `Data.define` record and its signature differ, or sig/ declares a `< Data` class twice")
  task(:lint_data) do
    require_relative "rakelib/sig_check"

    signatures = read_files("{,sandbox/}sig/**/*.rbs")
    offences = SigCheck.reopened_data_classes(signatures) +
      SigCheck.mismatched_data_members(read_files("{,sandbox/}lib/**/*.rb"), signatures)
    abort(offences.join("\n")) unless offences.empty?
  end

  desc("Fail if a signature the gem ships names a type that only sig/_private declares")
  task(:validate_shipped) do
    require "steep"

    require_relative "rakelib/sig_check"

    steepfile = Pathname("Steepfile").expand_path
    project = Steep::Project.new(steepfile_path: steepfile)
    Steep::Project::DSL.parse(project, steepfile.read, filename: steepfile.to_s)
    errors = SigCheck.shipped_errors(project.targets.fetch(0).new_env_loader, Dir["sig/*"] - ["sig/_private"])
    next if errors.empty?

    abort(
      [
        *errors,
        "A project that installs the gem loads sig/ without sig/_private: declare the type in the file of the " \
          "namespace that uses it, as an interface of the methods used, an empty module when a signature extends or " \
          "includes it, or an empty class when one inherits from it"
      ].join("\n")
    )
  end
end

namespace(:steep) do
  desc("Type-check lib/ and sandbox/ with Steep")
  task(:check) do
    sh("steep check --no-daemon #{ENV.fetch("STEEP_OPTS", "")}".strip)
  end
end

desc("Check the RBS collection is current, lint the signatures, then type-check")
task(
  typecheck: %w[
    rbs:collection_check
    rbs:lint_stale
    rbs:lint_inline
    rbs:lint_data
    rbs:validate_shipped
    steep:check
  ]
)

desc("Build the gem into pkg/, then install it into an empty GEM_HOME and check it loads and runs")
task(:build) do
  spec = Gem::Specification.load(GEMSPEC)
  missing = Dir["exe/*", "lib/**/*.rb", "sig/**/*.rbs"] - spec.files
  abort("#{GEMSPEC} leaves out #{missing.join(", ")}") unless missing.empty?

  gem_file = File.join("pkg", spec.file_name)
  FileUtils.mkdir_p(%w[pkg tmp])
  sh("gem", "build", GEMSPEC, "--output", gem_file)

  Dir.mktmpdir("install", "tmp") do |dir|
    gem_home = File.expand_path(dir)
    gem_path_with_bundled_dependencies = [gem_home, *Gem.path].join(File::PATH_SEPARATOR)
    env = {"GEM_HOME" => gem_home, "GEM_PATH" => gem_path_with_bundled_dependencies}
    load_every_shipped_file = <<~RUBY
      require 'lyre'
      spec = Gem.loaded_specs.fetch('riffer-lyre')
      abort "loaded \#{spec.full_gem_path}, not the built gem" unless spec.full_gem_path.start_with?(ENV['GEM_HOME'])
      Zeitwerk::Loader.eager_load_all
      puts "loaded riffer-lyre \#{Lyre::VERSION} from the built gem"
    RUBY
    Bundler.with_unbundled_env do
      sh(env, "gem", "install", "--local", "--no-document", gem_file)
      sh(env, RbConfig.ruby, "-e", load_every_shipped_file, verbose: false)
      sh(env, File.join(gem_home, "bin", "lyre"), "check", "profiles/example")
    end
  end
end
