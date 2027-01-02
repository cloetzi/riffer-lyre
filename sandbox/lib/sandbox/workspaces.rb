# frozen_string_literal: true

class Sandbox::Workspaces
  def initialize(folders, evaluator)
    @folders = folders
    @evaluator = evaluator
    @turn = Mutex.new
  end

  def run(workspace, code, connection, files: [])
    take_turn do
      next if connection.wait_readable(0)

      missing = @folders.missing(workspace, files)
      next {"event" => "missing", "paths" => missing} if missing.any?

      yield
      new_folder = !@folders.exist?(workspace)
      @folders.make(workspace) if new_folder
      new_values = !@evaluator.values?(workspace)
      result = @evaluator.run(workspace, @folders.path(workspace), code, connection)
      {"event" => "finished", **result, "new_folder" => new_folder, "new_values" => new_values}
    end
  end

  def store(workspace, path, bytes)
    take_turn do
      new_folder = !@folders.exist?(workspace)
      @folders.make(workspace) if new_folder
      problem = @folders.store(workspace, path, bytes)
      problem ? refusal(problem) : {"event" => "stored", "new_folder" => new_folder}
    end
  end

  def read(workspace, path)
    bytes = ""
    answer = take_turn do
      bytes, problem = @folders.read(workspace, path)
      problem ? refusal(problem) : {"event" => "file", "size" => bytes.bytesize}
    end

    [answer, bytes]
  end

  def reset(workspace)
    take_turn do
      @evaluator.drop(workspace)
      @folders.remove(workspace)
      {"event" => "reset"}
    end
  end

  def keep(workspaces, connection)
    take_turn do
      next if connection.wait_readable(0)

      @evaluator.keep(workspaces)
      @folders.keep(workspaces)
      {"event" => "reset"}
    end
  end

  def reset_all
    take_turn do
      @evaluator.clear
      @folders.keep([])
      {"event" => "reset"}
    end
  end

  def end_values
    @turn.synchronize { @evaluator.close }
  end

  private

  def take_turn(&)
    @turn.synchronize(&)
  rescue SystemCallError => e
    refusal(e.message)
  end

  def refusal(reason) = {"event" => "refused", "reason" => reason}
end
