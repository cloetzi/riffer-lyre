# frozen_string_literal: true

class Lyre::Workspaces::Tidying
  def initialize(workspaces)
    @workspaces = workspaces
    @cancelled = false
  end

  def id = "workspaces"

  def run = @workspaces.tidy { @cancelled }

  def cancel
    @cancelled = true
  end

  def give_up = nil
end
