# frozen_string_literal: true

require "prism"
require "rbs"

module SigCheck
  extend self

  INLINE_ANNOTATION = /\A#(?:[:\[]|\s*@rbs\b)/

  def reopened_data_classes(files)
    files
      .flat_map { |path, content| declarations(parse(path, content)) }
      .group_by(&:first)
      .flat_map { |name, named| reopens(name, named.map(&:last)) }
  end

  def inline_annotations(files)
    files.flat_map do |path, code|
      annotations = Prism.parse_comments(code).select { |comment| comment.slice.match?(INLINE_ANNOTATION) }
      annotations.map do |comment|
        "#{path}:#{comment.location.start_line}: `#{comment.slice}` is an inline type annotation, which rubyfmt " \
          "moves off the code it types: declare the type in sig/, or a local variable's with " \
          "`# @type var name: Type` on the line above it."
      end
    end
  end

  def mismatched_data_members(sources, signatures)
    declared = signatures
      .flat_map { |path, content| declarations(parse(path, content)) }
      .to_h { |name, decl| [name.to_s, decl] }
    sources.flat_map do |path, code|
      data_definitions(Prism.parse(code).value).filter_map do |name, members, line|
        decl = declared[name]
        next if decl.nil? || declares_members?(decl, members)

        "#{path}:#{line}: #{name} has the members #{members.join(", ")}, but #{location(decl)} doesn't declare " \
          "an `attr_reader` for exactly those and a `self.new` that takes exactly those keywords."
      end
    end
  end

  def shipped_errors(loader, shipped_paths)
    shipped_paths.each { |path| loader.add(path: Pathname(path)) }
    env = RBS::Environment.from_loader(loader).resolve_type_names
    shipped = shipped_paths.map { |path| File.expand_path(path) }
    validation_errors(env)
      .filter_map { |error| error.message if shipped?(error, shipped) }
      .uniq
  end

  private

  def validation_errors(env)
    builder = RBS::DefinitionBuilder.new(env:)
    validator = RBS::Validator.new(env:)
    builds = env.class_decls.keys.flat_map { |name| [[:build_instance, name], [:build_singleton, name]] } +
      env.interface_decls.keys.map { |name| [:build_interface, name] }
    types = (env.type_alias_decls.values + env.constant_decls.values).map { |entry| entry.decl.type }
    builds.flat_map { |build, name| definition_errors(validator) { builder.public_send(build, name) } } +
      types.flat_map { |type| type_errors(validator, type) }
  end

  def definition_errors(validator)
    yield.each_type.flat_map { |type| type_errors(validator, type) }
  rescue RBS::BaseError => e
    [e]
  end

  def type_errors(validator, type)
    validator.validate_type(type, context: nil)
    []
  rescue RBS::BaseError => e
    [e]
  end

  def shipped?(error, shipped)
    path = File.expand_path(error.location.buffer.name.to_s)
    shipped.any? { |root| path == root || path.start_with?("#{root}/") }
  end

  def parse(path, content)
    RBS::Parser.parse_signature(RBS::Buffer.new(name: path, content:)).last
  end

  def declarations(decls, namespace = RBS::Namespace.empty)
    decls.flat_map do |decl|
      case decl
      when RBS::AST::Declarations::Class, RBS::AST::Declarations::Module
        name = decl.name.with_prefix(namespace).relative!
        [[name, decl], *declarations(decl.members, name.to_namespace)]
      else
        []
      end
    end
  end

  def reopens(name, decls)
    data_class = decls.find { |decl| data_class?(decl) }
    return [] unless data_class

    decls.reject { |decl| decl.equal?(data_class) }.map do |decl|
      "#{location(decl)}: declares #{name} again, but #{location(data_class)} declares it `< Data`. " \
        "Steep can't see what a reopened `Data.define` record adds: use a plain class instead, frozen when " \
        "nothing changes, with typed readers and a typed `initialize`."
    end
  end

  def data_class?(decl)
    decl.is_a?(RBS::AST::Declarations::Class) && decl.super_class&.name&.absolute! == RBS::TypeName.parse("::Data")
  end

  def data_definitions(node, namespace = [])
    case node
    when Prism::ModuleNode, Prism::ClassNode
      data_definitions(node.body, [*namespace, node.constant_path.slice])
    when Prism::ConstantWriteNode
      return [] unless data_define?(node.value)

      members = node.value.arguments.arguments.grep(Prism::SymbolNode).map { |symbol| symbol.unescaped.to_sym }
      [[[*namespace, node.name].join("::"), members, node.location.start_line]]
    when nil
      []
    else
      node.compact_child_nodes.flat_map { |child| data_definitions(child, namespace) }
    end
  end

  def data_define?(node)
    node.is_a?(Prism::CallNode) && node.name == :define && node.receiver&.slice == "Data" && node.arguments
  end

  def declares_members?(decl, members)
    readers = decl.members.grep(RBS::AST::Members::AttrReader).map(&:name)
    constructor = decl
      .members
      .grep(RBS::AST::Members::MethodDefinition)
      .find { |method| method.name == :new && method.kind == :singleton }
    keywords = constructor ? constructor.overloads.map { |overload| keywords(overload.method_type.type) } : []
    [readers, *keywords.reject(&:empty?)].all? { |names| names.sort == members.sort } && keywords.any?(&:any?)
  end

  def keywords(function)
    return [] if function.is_a?(RBS::Types::UntypedFunction)

    function.required_keywords.keys + function.optional_keywords.keys
  end

  def location(node)
    "#{node.location.buffer.name}:#{node.location.start_line}"
  end
end
