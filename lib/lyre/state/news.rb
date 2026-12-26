# frozen_string_literal: true

class Lyre::State::News
  def initialize(reviews, &told)
    @reviews = reviews
    @told = told
    @mutex = Mutex.new
  end

  def add(episode, review)
    @mutex.synchronize { @reviews = {**@reviews, episode => review} }
  end

  def replace(reviews)
    @mutex.synchronize { @reviews = reviews }
  end

  def tell(&)
    reviews = @mutex.synchronize { @reviews }
    reviews.each do |episode, review|
      review.lines.each(&)
      @told.call(episode, review)
      @mutex.synchronize { @reviews = @reviews.except(episode) }
    end
  end
end
