# frozen_string_literal: true

require "json"
require "open3"

class Lyre::Channel::Matrix::Sidecar
  PROGRAM = "lyre-matrix"
  ENVIRONMENT = %w[PATH SSL_CERT_FILE SSL_CERT_DIR HTTPS_PROXY https_proxy NO_PROXY no_proxy].freeze
  CLOSE_SECONDS = 5
  OWNER_ONLY = 0o077

  def self.start(mode, settings, folder:, env:, position: nil, program: PROGRAM)
    store_key, problems = Lyre::Config::Secrets.resolve_key("channel", settings.name, names: settings.store_key, env:)
    raise Lyre::Invalid, problems unless store_key

    sidecar = new(program, env.slice(*ENVIRONMENT).merge("SQLITE_TMPDIR" => folder))
    sidecar.write(
      {
        "mode" => mode,
        "folder" => folder,
        "homeserver" => settings.homeserver,
        "user" => settings.user,
        "allowed" => settings.allowed,
        "store_key" => store_key,
        "position" => position
      }
    )
    sidecar
  rescue Errno::ENOENT
    raise Lyre::Invalid, ["channel #{settings.name}: the program #{program} is not on PATH"]
  end

  private_class_method :new

  def initialize(program, env)
    @input, @output, @process = Open3.popen2(env, program, unsetenv_others: true, pgroup: true, umask: OWNER_ONLY)
    @mutex = Mutex.new
  end

  def write(command)
    @mutex.synchronize do
      @input.puts(JSON.generate(command))
      @input.flush
    end

  rescue Errno::EPIPE
    nil
  end

  def each_event
    @output.each_line { |line| yield(JSON.parse(line)) }
  end

  def close(seconds: CLOSE_SECONDS)
    @input.close
    Process.kill("KILL", @process.pid) unless @process.join(seconds)
    @process.value
  end
end
