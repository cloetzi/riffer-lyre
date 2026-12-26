# frozen_string_literal: true

Lyre::Reminders::Reminder = Data.define(:at, :cron, :text, :prompt, :about)
