# frozen_string_literal: true

class Lyre::Daemon::Reminders
  LATE_SECONDS = 120

  def initialize(reminders, last_runs, routers, on:, log:)
    @reminders = reminders
    @routers = routers
    @on = on
    @log = log
    @current = []
    @last_runs = last_runs
    @texts = Lyre::Schedule::Timetable.new(last_runs) {
      repeated { |reminder| Lyre::Reminders::Contents.text(reminder) }
    }
  end

  def read
    @current = @on ? @reminders.all : []
  end

  def names = @current.filter_map { |saved| name_of(saved) if saved.reminder.cron }

  def quiet_jobs
    repeated { |reminder| Lyre::Reminders::Contents.repeated_prompt(reminder) }
  end

  def run_due(now)
    router = @routers.values.find(&:last_room)
    return unless router

    @current.each do |saved|
      at = saved.reminder.at
      run_once(router, saved, at, now) if at && at <= now
    end

    @texts.due(now).each { |job| say_again(router, job, now) }
  end

  def next_at(now)
    [@texts.next_at(now), *@current.filter_map { |saved| saved.reminder.at }.select { |at| at > now }].compact.min
  end

  private

  def repeated
    channel = @routers.keys.first.to_s
    @current.filter_map do |saved|
      cron = saved.reminder.cron
      prompt = yield(saved.reminder)
      Lyre::Reminders::Repetition.job(name_of(saved), cron, prompt, channel) if cron && prompt
    end
  end

  def run_once(router, saved, at, now)
    name = name_of(saved)
    id = "#{name}-#{at.to_i}"
    text = Lyre::Reminders::Contents.text(saved.reminder)
    meant_for = Lyre::Reminders::Moment.show(at, now) if now - at > LATE_SECONDS
    if text
      router.say(id, [meant_for, text].compact.join(": "), job: name)
    else
      late = "\n\nThis was meant for #{meant_for}, but could not run then." if meant_for
      prompt = "#{Lyre::Reminders::Contents.prompt(saved.reminder)}#{late}"
      router.run(id, Lyre::Schedule::Request.text(name, prompt, now), source: "job")
    end

    @reminders.remove(saved, source: "lyre")
    @log.call("#{name}: started")
  end

  def say_again(router, job, now)
    name = job.name
    @last_runs.start(name, now)
    router.say("#{name}-#{now.to_i}", job.prompt, job: name)
    @log.call("#{name}: started")
  end

  def name_of(saved) = "reminder-#{saved.id}"
end
