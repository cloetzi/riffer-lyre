# frozen_string_literal: true

module Lyre::Config::Merge
  extend self

  Result = Data.define(:settings, :sources)

  def call(shared:, shared_path:, profile:, profile_path:)
    shared_settings = shared || {}
    settings = merge(shared_settings, profile)
    sources = sources_of(shared_settings, shared_path).merge(sources_of(profile, profile_path))
    Result.new(settings:, sources: sources.slice(*leaves(settings).keys))
  end

  def leaves(settings)
    settings
      .flat_map do |key, value|
        next [[key, value]] unless value.is_a?(Hash) && value.any?

        leaves(value).map { |child, leaf| ["#{key}.#{child}", leaf] }
      end
      .to_h
  end

  private

  def merge(shared, profile, parents = [])
    shared.merge(profile) do |key, shared_value, profile_value|
      if shared_value.is_a?(Hash) && profile_value.is_a?(Hash) && parents != %w[mcp servers]
        merge(shared_value, profile_value, [*parents, key])
      else
        profile_value
      end
    end
  end

  def sources_of(settings, path)
    leaves(settings).transform_values { path }
  end
end
