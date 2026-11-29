# frozen_string_literal: true

require 'json_schemer'

module Blolol
  module ChatCommandSyntax
    #
    # A command's typed signature: its positional arguments and options, as a subset of JSON
    # Schema. Each property is one argument or option, which is the shape of an LLM tool's input
    # schema, and of Wheaties.invoke's keyword arguments. Chat syntax is in `x-` keywords, which
    # JSON Schema ignores:
    #
    # - `x-position` (0, 1, 2…) makes a property a positional argument. Any other is an option,
    #   `--name` in chat (with underscores as hyphens).
    # - `x-rest` makes the last positional argument, a string, take the rest of the line.
    # - `x-short` gives an option a one-letter alias, like `-c`.
    #
    # This class reads a signature, binds arguments typed in chat to it and describes how to call
    # it (#usage), as chat's usage replies and command tests do. Checking that a
    # signature is valid is blolol-web's job (Command::Signature, which adds it, and its
    # meta-schema), since that's where signatures are saved.
    #
    class Signature
      # A call's arguments, by name, and what's wrong with them. Each error has a JSON pointer to
      # the argument it's about, like /args/0 or /options/count, and a detail message.
      Binding = Data.define(:values, :errors) do
        def valid?
          errors.empty?
        end
      end

      attr_reader :schema

      # `schema` is a Hash with String or Symbol keys. Anything else is kept as it is, so a
      # subclass can say why it isn't a signature.
      def initialize(schema)
        @schema = schema.is_a?(Hash) ? deep_stringify(schema) : schema
      end

      def properties
        schema.fetch('properties', {})
      end

      # Positional arguments' names and schemas, in order
      def positionals
        properties.select { |_, property| property.key?('x-position') }
          .sort_by { |_, property| property['x-position'] }.to_h
      end

      # Options' names and schemas
      def options
        properties.reject { |_, property| property.key?('x-position') }
      end

      def required
        schema.fetch('required', [])
      end

      # The signature as a plain JSON Schema, without chat syntax, for tool definitions
      def to_json_schema
        without_extensions(schema).except('$schema')
      end

      # How to call the command in chat, like `weather [-u|--units <metric|imperial>] <place...>`.
      # Options come first, as chat parses them anywhere.
      def usage(name)
        options_usage = options.map do |option_name, property|
          flag = "--#{option_name.tr('_', '-')}"
          flag = "-#{property['x-short']}|#{flag}" if property['x-short']
          flag += " <#{value_hint(option_name, property)}>" unless property['type'] == 'boolean'
          "[#{flag}]"
        end

        positionals_usage = positionals.map do |argument_name, property|
          hint = if property['type'] == 'array'
            "#{value_hint(argument_name, property['items'])}..."
          elsif property['x-rest']
            "#{argument_name}..."
          else
            value_hint(argument_name, property)
          end
          required.include?(argument_name) ? "<#{hint}>" : "[#{hint}]"
        end

        [name, *options_usage, *positionals_usage].join(' ')
      end

      # Names a call's positional arguments, then checks them and its options against the
      # signature, with defaults filled in for anything left out. Formats aren't checked, since a
      # duration or a user is still written as it's typed in chat.
      def bind(args: [], options: {})
        errors = []
        values, pointers = bind_positionals(Array(args), errors)

        options.to_h.each do |name, value|
          name = name.to_s
          if positionals.key?(name)
            errors << { pointer: "/options/#{name}",
              detail: "#{name} is an argument, not an option" }
          else
            values[name] = value
            pointers[name] = "/options/#{name}"
          end
        end

        properties.each do |name, property|
          values[name] = property['default'] if property.key?('default') && !values.key?(name)
        end

        validator.validate(values).each do |error|
          name = error['data_pointer'].split('/')[1]
          pointer = name ? pointers.fetch(name, "/options/#{name}") : ''
          errors << { pointer:, detail: error['error'] }
        end

        Binding.new(values:, errors:)
      end

      private

      # Maps positional arguments onto their names. The last positional argument collects any
      # extras if it repeats, or joins them with spaces if it takes the rest of the line.
      def bind_positionals(args, errors)
        values = {}
        pointers = {}

        positionals.each_with_index do |(name, property), index|
          break if index >= args.size

          last = index == positionals.size - 1
          value = if last && property['type'] == 'array' then args[index..]
          elsif last && property['x-rest'] then args[index..].join(' ')
          else args[index]
          end

          values[name] = value
          pointers[name] = "/args/#{index}"
        end

        last = positionals.values.last
        collects = last && (last['type'] == 'array' || last['x-rest'])
        if args.size > positionals.size && !collects
          count = positionals.size
          errors << { pointer: "/args/#{count}",
            detail: "takes at most #{count} argument#{'s' unless count == 1}" }
        end

        [values, pointers]
      end

      # A placeholder for a value: its choices, if it has them, or its name
      def value_hint(name, property)
        property['enum'] ? property['enum'].join('|') : name
      end

      # Checks values against the signature, without its formats
      def validator
        @validator ||= JSONSchemer.schema(to_json_schema, format: false)
      end

      def without_extensions(value)
        case value
        when Hash
          value.reject { |key, _| key.start_with?('x-') }
            .transform_values { |item| without_extensions(item) }
        when Array then value.map { |item| without_extensions(item) }
        else value
        end
      end

      def deep_stringify(value)
        case value
        when Hash then value.to_h { |key, item| [key.to_s, deep_stringify(item)] }
        when Array then value.map { |item| deep_stringify(item) }
        else value
        end
      end
    end
  end
end
