# frozen_string_literal: true

module TimeStamps
  def self.remove(text) = text.sub(/\A\[\w{3} \d{4}-\d\d-\d\d \d\d:\d\d\] /, "")
end
