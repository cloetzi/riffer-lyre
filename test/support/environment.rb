# frozen_string_literal: true

module Environment
  extend self

  def with(variables)
    before = variables.to_h { |name, _value| [name, ENV.fetch(name, nil)] }
    ENV.update(variables)
    yield
  ensure
    ENV.update(before)
  end

  def with_proxy(url, &)
    with({"http_proxy" => url, "https_proxy" => url, "no_proxy" => nil, "NO_PROXY" => nil}, &)
  end
end
