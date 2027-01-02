# frozen_string_literal: true

require "test_helper"

describe Lyre::RefusedPhoto do
  def refused?(error) = Lyre::RefusedPhoto.reported_by?(error)

  def answer(status, message = "Bad request") = Riffer::APIError.new(message, status:)

  it "knows a provider that takes no files" do
    assert(refused?(Riffer::FileUnsupportedError.new("no files")))
  end

  it "takes an answer for a refusal that says that the request itself is wrong" do
    assert_equal([true] * 4, [400, 413, 415, 422].map { |status| refused?(answer(status)) })
  end

  it "takes any other answer for one only when it is about the picture" do
    errors = [500, 404, nil].flat_map do |status|
      [answer(status, "Failed to load image or audio file"), answer(status, "Something else broke")]
    end

    assert_equal([true, false] * 3, errors.map { |error| refused?(error) })
  end

  it "never takes a wrong key, a slow endpoint or a rate limit for one" do
    assert_equal([false] * 4, [401, 403, 408, 429].map { |status| refused?(answer(status, "image limit")) })
  end

  it "never takes a failure without an answer for one" do
    assert_equal([false] * 2, [Riffer::TimeoutError, Riffer::Error].map { |error| refused?(error.new("image")) })
  end
end
