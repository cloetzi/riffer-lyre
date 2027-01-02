# frozen_string_literal: true

class FakeSandbox
  attr_reader :calls
  attr_accessor :down

  def initialize
    @calls = []
    @down = false
  end

  def run(workspace, code, _files) = [done?([:run, workspace, code]), :ran].last

  def read(workspace, path) = [done?([:read, workspace, path]), "bytes"].last

  def reset?(workspace) = done?([:reset, workspace])

  def keep?(workspaces) = done?([:keep, workspaces])

  def reset_all? = done?([:reset_all])

  private

  def done?(call)
    @calls << call
    !@down
  end
end
