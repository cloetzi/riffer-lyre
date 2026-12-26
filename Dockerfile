FROM ruby:4.1.0-preview2-trixie@sha256:3d00c9ec7172d920dd647a32c22b15905d59a385bc36e462ac8bc7c702ae634b AS gems

ENV BUNDLE_FROZEN=1 BUNDLE_WITHOUT=development:test
WORKDIR /app
COPY Gemfile Gemfile.lock riffer-lyre.gemspec ./
COPY lib/lyre/version.rb lib/lyre/
RUN bundle install && rm -r "$GEM_HOME/cache"

FROM ruby:4.1.0-preview2-slim-trixie@sha256:2c8e62163a80c5305b66a830437b36f6d9602ae9a76f5d590b25e9f6fdf611f6

ENV BUNDLE_FROZEN=1 BUNDLE_WITHOUT=development:test
RUN chmod 755 "$GEM_HOME" && install --directory --mode=700 --owner=10001 --group=10001 /state
COPY --from=gems /usr/local/bundle /usr/local/bundle
COPY . /app
USER 10001:10001
ENTRYPOINT ["/app/exe/lyre"]
CMD ["serve", "--state", "/state", "/profiles/example"]
