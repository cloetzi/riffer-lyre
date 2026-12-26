# Docker Hub has no image of the final Ruby 4.1 yet: https://github.com/cloetzi/riffer-lyre/issues/102
FROM buildpack-deps:trixie@sha256:9ee2912b56201d736f585ef31f2ded84cd003b072c500d771d754d02c7f66dcc AS ruby

ADD --checksum=sha256:8376efd7f7bc01d7ab3af91da06f84eac2116092a06f1d01123eef4c0aba0236 \
  https://cache.ruby-lang.org/pub/ruby/4.1/ruby-4.1.0.tar.xz /tmp/ruby.tar.xz
WORKDIR /tmp/ruby
RUN tar --extract --file=/tmp/ruby.tar.xz --strip-components=1 \
  && ./configure --disable-install-doc \
  && make --jobs="$(nproc)" \
  && make install

FROM ruby AS gems

ENV BUNDLE_FROZEN=1 BUNDLE_WITHOUT=development:test
WORKDIR /app
COPY Gemfile Gemfile.lock riffer-lyre.gemspec ./
COPY lib/lyre/version.rb lib/lyre/
RUN bundle install && rm -r "$(gem env gemdir)/cache" /usr/local/lib/libruby-static.a

FROM rust:1.100.1-trixie@sha256:d8efef4176c256ac3b3a94cb964ce570e37906df5a818b4e8a0993a886b5932f AS sidecar

COPY sidecar /sidecar
RUN cargo build --release --locked --manifest-path /sidecar/Cargo.toml

FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

ENV LANG=C.UTF-8 BUNDLE_FROZEN=1 BUNDLE_WITHOUT=development:test
RUN apt-get update \
  && apt-get install --yes --no-install-recommends ca-certificates libffi8 libgmp10 libssl3t64 libyaml-0-2 tzdata zlib1g \
  && rm -r /var/lib/apt/lists/* \
  && install --directory --mode=700 --owner=10001 --group=10001 /state
COPY --from=gems /usr/local /usr/local
COPY --from=sidecar /sidecar/target/release/lyre-matrix /usr/local/bin/
COPY . /app
USER 10001:10001
ENTRYPOINT ["/app/exe/lyre"]
CMD ["serve", "--state", "/state", "/profiles/example"]
