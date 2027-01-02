# frozen_string_literal: true

module Lyre::RefusedPhoto
  REFUSED = [400, 413, 415, 422].freeze
  UNRELATED = [401, 403, 408, 429].freeze
  # llama.cpp answers 500 to a picture that it can't read, and only the text says why:
  # https://github.com/ggml-org/llama.cpp/blob/master/tools/server/server-common.cpp
  PHRASES = /\bimages?\b|\bmmproj\b|\bmultimodal\b/i

  def self.reported_by?(error)
    case error
    when Riffer::FileUnsupportedError
      true
    when Riffer::APIError
      status = error.status
      return true if REFUSED.include?(status)

      !UNRELATED.include?(status) && Riffer::Rig::Runtime::ErrorMessage.of(error).match?(PHRASES)
    else
      false
    end
  end
end
