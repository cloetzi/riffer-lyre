# frozen_string_literal: true

Lyre::Attachment = Data.define(:kind, :media_type, :size, :filename, :reference, :sha256)
