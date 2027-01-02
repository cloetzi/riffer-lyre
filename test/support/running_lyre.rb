# frozen_string_literal: true

require "English"
require "fileutils"
require "open3"
require "rbconfig"

class RunningLyre
  EXE = File.expand_path("../../exe/lyre", __dir__)
  UNSET = Lyre::Providers::ENDPOINT_VARIABLES.to_h { |name| [name, nil] }.freeze

  attr_reader :programs, :state_dir

  def initialize(folder, env:)
    @programs = FileUtils.mkdir_p(File.join(folder, "programs")).fetch(0)
    @state_dir = File.join(folder, "state")
    @output = File.join(folder, "output")
    @env = {**UNSET, **env, "PATH" => [@programs, ENV.fetch("PATH")].join(File::PATH_SEPARATOR)}
  end

  def serve(profile_dir)
    arguments = ["serve", "--dev", "--state", @state_dir, profile_dir]
    process = Process.spawn(@env, RbConfig.ruby, EXE, *arguments, %i[out err] => [@output, "a"])
    begin
      yield
    ensure
      Process.kill("TERM", process)
      Process.wait(process)
    end

    $CHILD_STATUS.exitstatus
  end

  def talk(*)
    Open3.popen2(@env, RbConfig.ruby, EXE, *, err: [@output, "a"]) do |input, output, process|
      yield(input, output)
      process.value.exitstatus
    end
  end

  def output = File.read(@output)
end
