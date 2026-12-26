# frozen_string_literal: true

require "test_helper"

describe Lyre::Profile do
  def paths(profile)
    [profile.persona_path, profile.skills_dir, profile.settings_path, profile.shared_settings_path]
  end

  it "finds its files in its folder and the shared ones next to it" do
    assert_equal(
      %w[
        /srv/example/AGENTS.md
        /srv/example/skills
        /srv/example/.riffer/settings.json
        /srv/_shared/settings.json
      ],
      paths(Lyre::Profile.new("/srv/example"))
    )
  end

  it "labels its files without the folder around the profile" do
    profile = Lyre::Profile.new("/srv/example")

    assert_equal(
      %w[example/AGENTS.md example/skills example/.riffer/settings.json _shared/settings.json],
      [profile.persona_label, profile.skills_label, profile.settings_label, profile.shared_settings_label]
    )
  end

  it "holds an absolute path and the folder's name for a relative path that ends in a dot" do
    profile = Lyre::Profile.new("profiles/example/.")

    assert_equal([File.join(Dir.pwd, "profiles/example"), "example"], [profile.path, profile.name])
  end

  it "holds a path marked as UTF-8 when the given one is not" do
    profile = Lyre::Profile.new("/srv/é".b)

    assert_equal(["/srv/é", "é"], [profile.path, profile.name])
  end
end
