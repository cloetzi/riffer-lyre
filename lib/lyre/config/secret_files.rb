# frozen_string_literal: true

module Lyre::Config::SecretFiles
  extend self

  SUFFIX = "_FILE"

  def source(name, env)
    [name, "#{name}#{SUFFIX}"].find { |variable| Lyre::Config::Secrets.set?(variable, env) }
  end

  def fill(names, env)
    from_files = names.select { |name| Lyre::Config::Secrets.set?("#{name}#{SUFFIX}", env) }
    results = from_files.map { |name| read(name, env) }
    [env.merge(from_files.zip(results.map(&:first)).to_h.compact), results.flat_map(&:last)]
  end

  private

  def read(name, env)
    variable = "#{name}#{SUFFIX}"
    return [nil, ["#{name} and #{variable} are both set; unset one of them"]] if Lyre::Config::Secrets.set?(name, env)

    text, problems = Lyre::TextFile.read(env.fetch(variable), variable)
    return [nil, problems] unless text
    return [nil, ["#{variable}: file is empty"]] if text.strip.empty?

    [text.chomp, []]
  end
end
