# frozen_string_literal: true

class Lyre::Offers
  def initialize(saved, kinds, question)
    @saved = saved
    @kinds = kinds
    @question = question
    freeze
  end

  def make(output)
    of_kinds(@saved.waiting).each do |offer, kind|
      text = kind.question(offer.name)
      next @saved.finish(offer) unless text

      @question.ask(text, answers, output)
      return @saved.make(offer)
    end
  end

  def reopen
    @question.reopen(answers) if of_kinds(@saved.made).any?
  end

  private

  def answers
    Lyre::OpenQuestion::Answers.new(
      yes: -> { finish_made { |offer, kind| kind.accept(offer) }.compact.first },
      no: -> { finish_made { |offer, kind| kind.decline(offer) } },
      dropped: -> { @saved.made.each { |offer| @saved.put_back(offer) } }
    )
  end

  def finish_made
    of_kinds(@saved.made).map do |offer, kind|
      line = yield(offer, kind)
      @saved.finish(offer)
      line
    end
  end

  def of_kinds(offers)
    offers.filter_map do |offer|
      kind = @kinds[offer.kind]
      [offer, kind] if kind
    end
  end
end
