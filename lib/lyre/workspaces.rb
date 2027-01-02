# frozen_string_literal: true

require "securerandom"

class Lyre::Workspaces
  def initialize(sandbox, eraser, &live)
    @sandbox = sandbox
    @eraser = eraser
    @live = live
    @mutex = Mutex.new
    @used = []
    @swept = false
  end

  def run(workspace, code, files = nil, &)
    return Lyre::Sandbox::Failed.new(reason: Lyre::Sandbox::UNREACHABLE) unless forgotten?(&)

    @mutex.synchronize { @used |= [workspace] }
    @sandbox.run(workspace, code, files, &)
  end

  def read(workspace, path, &)
    return Lyre::Sandbox::Failed.new(reason: Lyre::Sandbox::NOT_GIVEN) unless forgotten?(&)

    @sandbox.read(workspace, path, &)
  end

  def run_beside_chats
    workspace = SecureRandom.uuid_v7
    -> (code, stopped) { run(workspace, code, &stopped) }
  end

  def reset_all?(&)
    done = @sandbox.reset_all?(&)
    @eraser.workspaces_erased if done
    done
  end

  def due(_now) = tidy? ? [] : [Tidying.new(self)]

  def next_at = nil

  def tidy(&)
    raise Lyre::Sandbox::NotReset unless forgotten?(&) && swept?(&) && unused.all? { |workspace| reset?(workspace, &) }
  end

  private

  def tidy? = @swept && unused.empty? && !@eraser.workspaces_left?

  def unused = @mutex.synchronize { @used.dup } - @live.call

  def forgotten?(&) = !@eraser.workspaces_left? || reset_all?(&)

  def swept?(&) = @swept ||= @sandbox.keep?(@live.call, &)

  def reset?(workspace, &)
    done = @sandbox.reset?(workspace, &)
    @mutex.synchronize { @used -= [workspace] } if done
    done
  end
end
