# frozen_string_literal: true

source "https://rubygems.org"

# Keep this bundle separate until ruby-lsp supports Prism 2:
# https://github.com/Shopify/ruby-lsp/issues/4277
gem "ruby-lsp", require: false
