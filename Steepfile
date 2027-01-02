# frozen_string_literal: true

D = Steep::Diagnostic

target(:lib) do
  signature("sig")

  check("lib")

  collection_config("rbs_collection.yaml")

  configure_code_diagnostics(D::Ruby.all_error)
end

target(:sandbox) do
  signature("sandbox/sig")

  check("sandbox/lib", "sandbox/server.rb", "sandbox/inner.rb")

  library("fileutils", "find", "json", "socket")

  configure_code_diagnostics(D::Ruby.all_error)
end
