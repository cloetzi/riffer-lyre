# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"
require "support/matrix_settings"
require "support/profile_folder"
require "tmpdir"

describe "the Matrix protocol" do
  let(:folder) { Dir.mktmpdir }
  let(:env) { {"PATH" => "#{folder}:#{ENV.fetch("PATH")}", "LYRE_MATRIX_KEY" => "store key"} }
  let(:commands) { read_lines("commands") }
  let(:events) { read_lines("events") }
  let(:login) do
    %w[password_needed identity_lost signed_in verification_needed verification_failed compare verified note done]
  end

  let(:serve) { %w[ready message position note sent not_sent fetched not_fetched failed] }

  after { FileUtils.remove_entry(folder) }

  def read_lines(name)
    File.readlines("test/fixtures/matrix_protocol/#{name}.jsonl", chomp: true, encoding: "UTF-8").map { |line|
      JSON.parse(line)
    }
  end

  def command(kind) = commands.find { |line| line["command"] == kind || line["mode"] == kind }

  def write_program(*steps)
    script = steps.map do |step|
      next "IFS= read -r line; printf '%s\\n' \"$line\" >> '#{folder}/received'" if step == :read

      "printf '%s\\n' '#{JSON.generate(events.find { |event| event.fetch("event") == step })}'"
    end

    path = File.join(folder, Lyre::Channel::Matrix::Sidecar::PROGRAM)
    File.write(path, ["#!/bin/sh", *script].join("\n"))
    File.chmod(0o700, path)
  end

  def received = File.readlines(File.join(folder, "received")).map { |line| JSON.parse(line) }

  it "has a place in Lyre for every event" do
    assert_equal(events.map { |event| event.fetch("event") }.uniq.sort, (login | serve).sort)
  end

  it "is what lyre login speaks" do
    profile = ProfileFolder.new
    profile.write_settings("model" => "mock/model", "channels" => {"matrix" => MatrixSettings::WRITTEN})
    write_program(:read, "password_needed", :read, "identity_lost", :read, *login[2..5], :read, *login[6..])
    out = StringIO.new
    Lyre::CLI::Login.call(
      Lyre::Profile.new(profile.path),
      File.join(folder, "state"),
      start_sidecar: Lyre::CLI::Login::START_SIDECAR,
      input: StringIO.new("sesame\ny\ny\n"),
      out:,
      err: out,
      env:
    )
    settings, *answers = received

    assert_equal(
      [command("login"), command("password"), command("new_identity"), command("compared")],
      [settings.merge(command("login").slice("folder")), *answers],
      out.string
    )
  ensure
    profile.remove
  end

  it "is what lyre serve speaks" do
    write_program(:read, *serve[0..3], :read, "sent", :read, "not_sent", :read, "not_fetched", :read, :read, "failed")
    seen = Queue.new
    settings = MatrixSettings.channel
    channel = Lyre::Channel::Matrix.open(
      settings,
      folder: command("serve").fetch("folder"),
      env:,
      log: seen.method(:<<)
    )
    channel.start(position: "s1", broken: seen.method(:<<), moved: seen.method(:<<)) do |message|
      seen << message.to_h.except(:channel)
    end

    channel.send_text("!home:example.org", "Hello", id: "$1-0")
    refused = begin
      channel.send_text("!home:example.org", "Again", id: "$1-1")
    rescue Lyre::Channel::RoomGone => e
      e.message
    end

    gone = begin
      channel.fetch_attachment("file of $1", stopped: -> { false })
    rescue Lyre::Channel::AttachmentGone => e
      e.message
    end

    channel.show_typing("!home:example.org", true)
    Thread.new do
      channel.send_file(
        "!home:example.org",
        "/state/runtime/outgoing/1",
        filename: "hikes.csv",
        caption: "Your hikes",
        id: "$1"
      )
    rescue Lyre::Channel::NotSent
      nil
    end

    message = {room: "!home:example.org", sender: "@owner:example.org", text: "Hi", id: "$1"}.merge(
      sent_at: Time.at(1.5),
      reply_to: "$0",
      attachments: [
        Lyre::Attachment.new(
          kind: "photo",
          media_type: "image/jpeg",
          size: 3,
          filename: nil,
          reference: "file of $1",
          sha256: nil
        ),
        Lyre::Attachment.new(
          kind: "voice",
          media_type: "audio/ogg",
          size: 4,
          filename: nil,
          reference: "file of $2",
          sha256: nil
        ),
        Lyre::Attachment.new(
          kind: "file",
          media_type: "application/pdf",
          size: 5,
          filename: "letter.pdf",
          reference: "file of $3",
          sha256: nil
        )
      ]
    )

    assert_equal(
      [
        [message, "s2", "channel matrix: left a room", "channel matrix: the homeserver does not answer"],
        ["no such room", "no such file"],
        [command("serve"), command("send"), command("fetch"), command("typing"), command("send_file")]
      ],
      [Array.new(4) { seen.pop(timeout: 5) }, [refused, gone], received.values_at(0, 1, 3, 4, 5)]
    )
  ensure
    channel.close
  end
end
