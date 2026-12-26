# frozen_string_literal: true

module Lyre::TimeZone
  FORM = %r{\A[A-Za-z][A-Za-z0-9_+-]*(?:/[A-Za-z0-9][A-Za-z0-9_+-]*)*\z}
  FOLDER = "/usr/share/zoneinfo"

  def self.problems(names)
    names.reject { |name| File.file?(File.join(FOLDER, name)) }.map do |name|
      "time zone #{name.inspect} is not in #{FOLDER} on this machine; " \
        "check the name, or install the time zones (tzdata)"
    end
  end

  def self.use(name, variables: ENV)
    return yield unless name

    before = variables.fetch("TZ", nil)
    begin
      variables["TZ"] = name
      yield
    ensure
      variables["TZ"] = before
    end
  end
end
