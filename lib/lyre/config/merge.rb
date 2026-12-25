# frozen_string_literal: true

module Lyre::Config::Merge
  extend self

  Result = Data.define(:settings, :sources)

  def call(shared:, shared_path:, profile:, profile_path:)
    shared_settings = shared || {}
    settings = merge(shared_settings, profile)
    sources = sources_of(shared_settings, shared_path).merge(sources_of(profile, profile_path))
    Result.new(settings:, sources: sources.slice(*leaf_keys(settings)))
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
    leaf_keys(settings).to_h { |key| [key, path] }
  end

  def leaf_keys(settings)
    settings.flat_map do |key, value|
      next [key] unless value.is_a?(Hash) && value.any?

      leaf_keys(value).map { |child| "#{key}.#{child}" }
    end
  end
end
