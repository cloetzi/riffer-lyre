# frozen_string_literal: true

require "psych"

class Lyre::Skills < Riffer::Skills::Backend
  def self.load(dir, label)
    folder = Riffer::Skills::FilesystemBackend.new(dir)
    [new(folder.list_skills.to_h { |skill| [skill, folder.read_skill(skill.name)] }), []]
  rescue ArgumentError, Psych::Exception, SystemCallError => e
    [new({}), ["#{label}: #{e.message}"]]
  end

  def initialize(bodies)
    super()
    @bodies = bodies.dup.freeze
    freeze
  end

  def list_skills = @bodies.keys

  def read_skill(name)
    _skill, body = @bodies.find { |skill, _body| skill.name == name }
    body || raise(Riffer::ArgumentError, "Skill not found: '#{name}'")
  end

  def texts
    @bodies.to_h do |skill, body|
      [skill.name, [skill.description, skill.disable_model_invocation.to_s, skill.metadata.inspect, body]]
    end
  end
end
