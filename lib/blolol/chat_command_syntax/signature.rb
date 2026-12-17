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
    #
    # A repeating positional argument (`"type": "array"`) gets a bracketed command's list as one
    # item, a list of its own items, so `.learn Yo ho [quotes]` gets `["Yo", "ho", ["First.",
    # "Second."]]`. #to_json_schema allows those lists.
    # - `x-short` gives an option a one-letter alias, like `-c`.
    #
    # A signature can also have subcommands, so `.fal generate a horse` runs fal's `generate`:
    #
    # - `x-subcommands` maps each subcommand's name to its own signature, with a `description` and
    #   chat aliases (`x-aliases`). Top-level options apply to every subcommand (#subcommand), and
    #   top-level positional arguments are main.rb's.
    # - `x-fallback` is what runs when the first word isn't a subcommand: `main.rb`, a
    #   subcommand's name, or nothing, in which case chat gets the usage. Triggers without
    #   arguments, like events, run main.rb when there's nothing (#trigger_target).
    # - `x-abbreviations` lets a prefix of exactly one subcommand's name run it, as in Vim.
    #
    # A subcommand's signature has the same shape as a command's, so subcommands could nest, but
    # Wheaties allows one level.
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

      # What an invocation runs: a subcommand's name, or nil for main.rb, and the signature its
      # arguments are checked against
      Target = Data.define(:subcommand, :signature)

      # An invocation names a subcommand that isn't there, or needs one and doesn't name one
      class UnknownSubcommand < ArgumentError; end

      # The fallback that runs main.rb
      MAIN = 'main.rb'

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

      # What a subcommand does, in a line
      def description
        schema['description']
      end

      # A subcommand's chat aliases, which match exactly
      def aliases
        schema.fetch('x-aliases', [])
      end

      # Subcommands' names and their own signatures, without the top-level options (#subcommand
      # adds them)
      def subcommands
        @subcommands ||= schema.fetch('x-subcommands', {}).transform_values do |subschema|
          self.class.new(subschema.is_a?(Hash) ? subschema : {})
        end
      end

      def subcommands?
        subcommands.any?
      end

      # `main.rb`, a subcommand's name, or nil
      def fallback
        schema['x-fallback']
      end

      def abbreviations?
        schema['x-abbreviations'] == true
      end

      # The signature a subcommand is called with: its own arguments and options, and the
      # top-level options. Nil when there's no subcommand by that name.
      def subcommand(name)
        own = subcommands[name.to_s]
        return unless own

        self.class.new(own.schema.except('x-aliases', 'description').merge(
          'type' => 'object',
          'properties' => options.merge(own.properties),
          'required' => own.required
        ))
      end

      # The signature main.rb is called with, without the subcommands
      def main
        self.class.new(schema.except('x-subcommands', 'x-fallback', 'x-abbreviations'))
      end

      # The subcommand `word` names in chat: a name, an alias, or, with abbreviations on, a prefix
      # of exactly one subcommand's name (#abbreviating). Aliases match exactly, and win over
      # prefixes, as in Vim. Case doesn't matter, as in v2's `subcommands!`. Nil when it names
      # none.
      def subcommand_name(word, abbreviate: abbreviations?)
        word = word.to_s.downcase
        return word if subcommands.key?(word)

        aliased, = subcommands.find do |_, signature|
          signature.aliases.any? { |name| name.downcase == word }
        end
        return aliased if aliased

        matches = abbreviate ? abbreviating(word) : []
        matches.first if matches.one?
      end

      # The subcommands whose names start with `word`
      def abbreviating(word)
        word = word.to_s.downcase
        word.empty? ? [] : subcommands.keys.select { |name| name.start_with?(word) }
      end

      # What an invocation from code, like `Wheaties.invoke(:fal, :generate, …)`, runs, as a
      # Target: the subcommand it names by its name or an alias, never an abbreviation, so adding
      # a subcommand can't break code, or else the fallback. Raises UnknownSubcommand.
      def target(subcommand = nil)
        unless subcommands?
          raise UnknownSubcommand, "doesn't have subcommands" if subcommand

          return Target.new(subcommand: nil, signature: self)
        end

        name = subcommand ? subcommand_name(subcommand, abbreviate: false) : fallback
        raise UnknownSubcommand, "#{subcommand} isn't a subcommand" if subcommand && !name
        raise UnknownSubcommand, 'needs a subcommand' unless name

        name == MAIN ? Target.new(subcommand: nil, signature: main) :
          Target.new(subcommand: name, signature: self.subcommand(name))
      end

      # What a trigger without arguments runs, as a Target: an event, a message pattern, a webhook
      # or a schedule. That's the fallback, as for #target, or main.rb when there's none, since
      # nobody typed the command, so there's nobody to give the usage to.
      def trigger_target
        return target if !subcommands? || fallback

        Target.new(subcommand: nil, signature: main)
      end

      # The signature as a plain JSON Schema, without chat syntax, for tool definitions
      def to_json_schema
        json_schema = without_extensions(schema).except('$schema')
        return json_schema if positionals.none? { |_, property| property['type'] == 'array' }

        json_schema.merge('properties' => json_schema['properties'].to_h do |name, property|
          [name, positionals.key?(name) ? with_nested_lists(property) : property]
        end)
      end

      # How to call the command in chat, like `weather [-u|--units <metric|imperial>] <place...>`.
      # Options come first, as chat parses them anywhere.
      #
      # A command with subcommands gets a line for itself, then one for each subcommand, with its
      # aliases and description, like `fal generate|gen|g [-m|--model <model>] <prompt...> —
      # Generate an image`. Its own line is main.rb's usage when it falls back to main.rb, and
      # otherwise `fal [-v|--verbose] <subcommand>`, or `[subcommand]` when it falls back to a
      # subcommand, which then says "(default)". With `subcommand:`, it's that subcommand's usage, top-level options
      # included, like `fal generate [-v|--verbose] [-m|--model <model>] <prompt...>`.
      def usage(name, subcommand: nil)
        if subcommand
          signature = self.subcommand(subcommand)
          return signature&.usage("#{name} #{subcommand}")
        end
        return line_usage(name) unless subcommands?

        head = if fallback == MAIN then main.line_usage(name)
        elsif fallback then "#{options_line(name)} [subcommand]"
        else "#{options_line(name)} <subcommand>"
        end
        lines = subcommands.map do |subcommand_name, signature|
          names = [subcommand_name, *signature.aliases].join('|')
          line = signature.line_usage("#{name} #{names}")
          line += " — #{signature.description}" if signature.description
          line += ' (default)' if fallback == subcommand_name
          line
        end

        [head, *lines].join("\n")
      end

      # What chat is told when `result`, from Arguments.bind, isn't valid, like `Usage: weather
      # <place...>`: the usage of the subcommand it named, or else the whole command's, which lists
      # them, as for the fallback. When the first word was the problem, an ambiguous prefix or not a
      # subcommand, it says so first.
      def usage_reply(name, result)
        named = result.subcommand if result.subcommand_word
        reply = "Usage: #{usage(name, subcommand: named)}"
        problem = result.errors.find do |error|
          error[:pointer] == '/subcommand' && error[:reason] != :missing
        end
        problem ? "#{problem[:detail]}. #{reply}" : reply
      end

      # The usage of this signature's own arguments and options, on one line, ignoring its
      # subcommands
      def line_usage(name)
        [options_line(name), *positionals_usage].join(' ')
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

      def options_line(name)
        options_usage = options.map do |option_name, property|
          flag = "--#{option_name.tr('_', '-')}"
          flag = "-#{property['x-short']}|#{flag}" if property['x-short']
          flag += " <#{value_hint(option_name, property)}>" unless property['type'] == 'boolean'
          "[#{flag}]"
        end

        [name, *options_usage].join(' ')
      end

      def positionals_usage
        positionals.map do |argument_name, property|
          hint = if property['type'] == 'array'
            "#{value_hint(argument_name, property['items'])}..."
          elsif property['x-rest']
            "#{argument_name}..."
          else
            value_hint(argument_name, property)
          end
          required.include?(argument_name) ? "<#{hint}>" : "[#{hint}]"
        end
      end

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

      # A repeating argument whose items may also be lists of them, from bracketed commands
      def with_nested_lists(property)
        return property unless property['type'] == 'array'

        items = property['items'] || {}
        property.merge('items' => { 'anyOf' => [items, { 'type' => 'array', 'items' => items }] })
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
