# frozen_string_literal: true

module SessionHeader
  def self.build(id: "a", cwd: "/profile", updated: nil)
    Riffer::Rig::Stores::Header.new(
      schema_version: 1,
      id: id,
      cwd: cwd,
      created_at: "2026-01-02T03:04:05.000Z",
      model: "mock/model",
      riffer_rig_version: "0.1",
      riffer_version: "0.2",
      title: "",
      updated: updated
    )
  end
end
