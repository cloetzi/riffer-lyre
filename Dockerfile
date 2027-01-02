FROM ruby:4.1.0-trixie@sha256:1708bf09b91141da03e853d11e20610753a2f9619c7fe2664b7b15c9b69ac3e2 AS gems

ENV BUNDLE_FROZEN=1 BUNDLE_WITHOUT=development:test
WORKDIR /app
COPY Gemfile Gemfile.lock riffer-lyre.gemspec ./
COPY lib/lyre/version.rb lib/lyre/
RUN bundle install && rm -r "$GEM_HOME/cache"

FROM rust:1.100.1-trixie@sha256:d8efef4176c256ac3b3a94cb964ce570e37906df5a818b4e8a0993a886b5932f AS sidecar

COPY sidecar /sidecar
RUN cargo build --release --locked --manifest-path /sidecar/Cargo.toml

FROM ruby:4.1.0-slim-trixie@sha256:f256d8e2a1229fae4c101291b0b4ed535682536c9255e65eb95d889551689f29 AS ruby

FROM ruby AS sandbox

COPY sandbox/server.rb sandbox/inner.rb /sandbox/
COPY sandbox/lib /sandbox/lib
USER 10002:10002
EXPOSE 4000
ENTRYPOINT ["ruby", "/sandbox/server.rb"]
CMD ["0.0.0.0", "4000", "/work", "/tmp", "64"]

FROM ruby

ENV BUNDLE_FROZEN=1 BUNDLE_WITHOUT=development:test
RUN chmod 755 "$GEM_HOME" && install --directory --mode=700 --owner=10001 --group=10001 /state
COPY --from=gems /usr/local/bundle /usr/local/bundle
COPY --from=sidecar /sidecar/target/release/lyre-matrix /usr/local/bin/
COPY . /app
USER 10001:10001
ENTRYPOINT ["/app/exe/lyre"]
CMD ["serve", "--state", "/state", "/profiles/example"]
