# frozen_string_literal: true

module Lyre::Extensions::Mcp
  MAX_IDENTIFIER_LENGTH = 64
  MAX_DEFINITION_LENGTH = 20_000
  MAX_PRINTED_NAME_LENGTH = 64

  Offer = Data.define(:extension, :definitions, :down, :left_out)

  def self.load(_profile, _settings)
    [Lyre::Extensions::Loaded.new({}) { |mcp, episode| mcp.extension.call(episode) }, []]
  end

  def self.call(servers, settings, approval_seconds: Lyre::Config::DEFAULT_APPROVAL_SECONDS, images: false)
    listings = servers.to_h { |server| [server, server.listing] }
    settings_by_name = settings.to_h { |server_settings| [server_settings.name, server_settings] }
    offered = listings.flat_map do |server, listing|
      offered_tools(server, listing.tools, settings_by_name.fetch(server.name), approval_seconds)
    end

    uses = offered.map { |_origin, identifier| identifier }.tally
    usable, unusable = offered.partition { |_origin, identifier, build| build && uses.fetch(identifier) == 1 }
    builds = usable.filter_map { |_origin, _identifier, build| build }
    left_out = unusable.map do |origin, identifier, _build, fault|
      "MCP tool #{origin} was left out: #{fault || "another tool has the same name, \"#{identifier}\""}"
    end

    # @type var down: Hash[String, String]
    down = {}
    listings.each do |server, listing|
      problem = listing.problem
      down[server.name] = problem if problem
    end

    Offer.new(
      extension: lambda do |episode|
        approve = episode ? episode.approve : Lyre::Mcp::AskingServer::NOBODY
        show = episode ? episode.show : -> (_message) { }
        waiting = Lyre::Mcp::Images.new if images
        Riffer::Rig.extension("mcp") do |rig|
          builds.each { |build| rig.tool(build.call(approve, waiting)) }
          show_images(rig, waiting, show) if waiting
        end
      end,
      definitions: usable.to_h { |origin, _identifier, _build, _fault, definition| [origin, definition] },
      down:,
      left_out:
    )
  end

  def self.show_images(rig, images, show)
    rig.on(:before_prompt) { images.clear }
    rig.on(:before_request) do |event|
      message = images.take
      show.call(message) if message
      message ? event.messages + [message] : event.messages
    end
  end

  private_class_method :show_images

  def self.offered_tools(server, definitions, settings, approval_seconds)
    definitions.filter_map do |definition|
      name = definition.name
      printed_name = Lyre::OneLine.of(name.to_s)[0, MAX_PRINTED_NAME_LENGTH].inspect
      origin = "#{printed_name} of server \"#{server.name}\""
      unless name.is_a?(String) && name.valid_encoding? && !name.strip.empty?
        next [origin, nil, nil, "its name is not a non-empty string", nil]
      end

      rule = Lyre::Mcp::ToolRules.decide(name, allow: settings.allow, ask: settings.ask)
      next if rule == :hide

      identifier = Lyre::Mcp::Tool.identifier(server.name, name)
      fault = definition_fault(identifier, definition)
      next [origin, identifier, nil, fault, nil] if fault

      build = lambda do |approve, images|
        asks = rule == :ask
        if asks
          patterns = settings.ask.select { |pattern| Lyre::Mcp::ToolRules.decide(name, ask: [pattern]) == :ask }
          asking = Lyre::Mcp::AskingServer.new(server, identifier:, patterns:, seconds: approval_seconds, approve:)
        end

        Lyre::Mcp::Tool.build(
          identifier,
          name,
          asking || server,
          definition,
          timeout: asks ? settings.timeout.to_f + approval_seconds.to_f : settings.timeout,
          max_result: settings.max_result,
          images:
        )
      end

      [origin, identifier, build, nil, [definition.description, definition.input_schema]]
    end
  end

  private_class_method :offered_tools

  def self.definition_fault(identifier, definition)
    if identifier.length > MAX_IDENTIFIER_LENGTH
      return "its name with the server's is longer than #{MAX_IDENTIFIER_LENGTH} characters"
    end

    schema = definition.input_schema
    unless schema.is_a?(Hash) && schema["type"] == "object"
      return "its input schema is not an object with \"type\": \"object\""
    end

    length = JSON.generate([definition.name, definition.description, schema]).length
    "its definition is longer than #{MAX_DEFINITION_LENGTH} characters" if length > MAX_DEFINITION_LENGTH
  rescue JSON::GeneratorError
    "its definition is not valid UTF-8"
  end

  private_class_method :definition_fault
end
