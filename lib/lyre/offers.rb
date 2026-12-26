# frozen_string_literal: true

class Lyre::Offers
  YES = /\A[^[:alnum:]]*yes[^[:alnum:]]*\z/i

  def initialize(saved, kinds)
    @saved = saved
    @kinds = kinds
    freeze
  end

  def make
    of_kinds(@saved.waiting).each do |offer, kind|
      question = kind.question(offer.name)
      next @saved.finish(offer) unless question

      yield(question)
      return @saved.make(offer)
    end
  end

  def answer(words)
    lines = of_kinds(@saved.made).map do |offer, kind|
      line = words.match?(YES) ? kind.accept(offer) : kind.decline(offer)
      @saved.finish(offer)
      line
    end

    lines.compact.first
  end

  private

  def of_kinds(offers)
    offers.filter_map do |offer|
      kind = @kinds[offer.kind]
      [offer, kind] if kind
    end
  end
end
