# frozen_string_literal: true

module Blolol
  module ChatCommandSyntax
    #
    # Splits a command's evaluated arguments (Evaluator tokens) into positional arguments and
    # options, by its signature, and checks them against it (Signature#bind). Options can go
    # anywhere: `--name value`, `--name=value`, `-n value` for an option with a short name, and just
    # `--name` for a boolean. `--` ends the options. Only bare words are options, so `"--count"`, in
    # quotes, is an argument.
    #
    # Values typed in chat are converted to the types the signature asks for: a number where it
    # wants text is the number as it was typed, and text that's a number where it wants one is that
    # number.
    #
    # A command without a signature, like most of the Ruby commands from v2, gets every argument as
    # it is, options and all, and parses them itself, as v2 commands did.
    #
    # A command with subcommands runs the one its first positional argument names, which must be a
    # bare word: a name, an alias or, if they're on, an abbreviation (Signature#subcommand_name).
    # Options can come before it or after it, and one before it that takes a value consumes the
    # next word, so in `.fal -m models gen a horse`, `models` is the model. The subcommand gets the
    # arguments after its name, checked against its signature, top-level options included. When
    # the first word isn't a subcommand, the fallback gets them all, and without a fallback, it's
    # an error (but triggers without arguments run main.rb, .bind_trigger). Errors about the
    # subcommand point at /subcommand, with a `reason`: `:missing`, `:unknown` or `:ambiguous`.
    #
    class Arguments
      # `subcommand` is the subcommand that runs, or nil for main.rb, and `subcommand_word` the
      # word that named it, as typed, or nil when it's the fallback
      Result = Data.define(:args, :options, :values, :errors, :subcommand, :subcommand_word) do
        def initialize(args:, options:, values:, errors:, subcommand: nil, subcommand_word: nil)
          super
        end

        def valid?
          errors.empty?
        end
      end

      LONG_OPTION = /\A--(?<name>[a-z0-9][a-z0-9_-]*)(?:=(?<value>.*))?\z/im
      SHORT_OPTION = /\A-(?<short>[a-z])\z/i
      END_OF_OPTIONS = '--'

      INTEGER = /\A[-+]?\d+\z/
      NUMBER = /\A[-+]?(?:\d+(?:\.\d*)?|\.\d+)\z/
      FALSE_WORDS = %w(false no off 0).freeze

      # `schema` is the command's effective signature, if it has one, as a Hash. Plain text and
      # random line commands ignore positional arguments, as in v2, so they pass
      # `positionals: false`.
      def self.bind(tokens, schema, positionals: true)
        new(tokens, schema, positionals:).bind
      end

      # Binds no arguments, for a trigger that has none, like an event or a webhook: a command with
      # subcommands runs its fallback, or main.rb when it has none (Signature#trigger_target),
      # rather than failing for a missing subcommand
      def self.bind_trigger(schema, positionals: true)
        signature = Signature.new(schema) if schema
        return bind([], schema, positionals:) unless signature&.subcommands?

        target = signature.trigger_target
        bind([], target.signature.schema, positionals:).with(subcommand: target.subcommand)
      end

      def initialize(tokens, schema, positionals:)
        @tokens = tokens
        @signature = Signature.new(schema) if schema
        @positionals = positionals
      end

      def bind
        return Result.new(args: @tokens.map(&:value), options: {}, values: nil, errors: []) unless
          @signature
        return bind_subcommand if @signature.subcommands?

        errors = []
        arg_tokens, options = split(errors)
        args = @positionals ? positional_values(arg_tokens) : []
        bound = @signature.bind(args:, options:)
        Result.new(args:, options:, values: bound.values, errors: errors + bound.errors)
      end

      private

      def bind_subcommand
        index = subcommand_index
        token = @tokens[index] if index
        word = token.value if token&.word?
        name = @signature.subcommand_name(word) if word

        if name
          tokens = @tokens.dup.tap { |rest| rest.delete_at(index) }
          return bind_target(@signature.target(name), tokens).with(subcommand_word: word)
        end

        matches = word && @signature.abbreviations? ? @signature.abbreviating(word) : []
        if matches.size > 1
          return failure(:ambiguous,
            "“#{word}” could be #{matches.join(', ').sub(/, (?=[^,]*\z)/, ' or ')}")
        end

        begin
          bind_target(@signature.target, @tokens)
        rescue Signature::UnknownSubcommand
          if token
            failure(:unknown, "“#{token.text || token.value}” isn't a subcommand")
          else
            failure(:missing, 'needs a subcommand')
          end
        end
      end

      def bind_target(target, tokens)
        self.class.new(tokens, target.signature.schema, positionals: @positionals).bind
          .with(subcommand: target.subcommand)
      end

      def failure(reason, detail)
        Result.new(args: @tokens.map(&:value), options: {}, values: nil,
          errors: [{ pointer: '/subcommand', detail:, reason: }])
      end

      # Where the first positional argument is, skipping options, and the values of those that
      # take one, by what any subcommand says they take. Nil when there's none, or when `--` comes
      # first.
      def subcommand_index
        index = 0

        while index < @tokens.size
          token = @tokens[index]
          flag = token.word? ? token.value : nil

          if flag == END_OF_OPTIONS
            return
          elsif flag && (match = LONG_OPTION.match(flag))
            index += 1 if match[:value].nil? && takes_value?(match[:name].tr('-', '_'), :name)
          elsif flag && (match = SHORT_OPTION.match(flag))
            index += 1 if takes_value?(match[:short], :short)
          else
            return index
          end

          index += 1
        end
      end

      # Whether an option, by name or short name, takes a value in any of the signature's
      # subcommands or at the top level
      def takes_value?(key, kind)
        signatures = [@signature, *@signature.subcommands.values]
        signatures.any? do |signature|
          signature.options.any? do |name, property|
            (kind == :name ? name : property['x-short']) == key && property['type'] != 'boolean'
          end
        end
      end

      def split(errors)
        tokens = @tokens.dup
        args = []
        options = {}

        until tokens.empty?
          token = tokens.shift
          flag = token.word? ? token.value : nil

          if flag == END_OF_OPTIONS
            args.concat(tokens)
            break
          elsif flag && (match = LONG_OPTION.match(flag))
            name = match[:name].tr('-', '_')
            inline = match[:value]
          elsif flag && (match = SHORT_OPTION.match(flag))
            name = short_names[match[:short]]
            inline = nil
          else
            args << token
            next
          end

          property = @signature.options[name] if name
          unless property
            errors << { pointer: "/options/#{name || flag}", detail: "#{flag} isn't an option" }
            next
          end

          if property['type'] == 'boolean'
            options[name] = inline.nil? || !FALSE_WORDS.include?(inline.downcase)
          elsif (value = inline ? text_token(inline) : tokens.shift)
            options[name] = coerce(value, property)
          else
            errors << { pointer: "/options/#{name}", detail: "#{flag} needs a value" }
          end
        end

        [args, options]
      end

      # Each positional argument converted for its property. The last one may collect the rest of
      # the arguments, as a list of its items, or as text.
      def positional_values(tokens)
        properties = @signature.positionals.values

        tokens.each_with_index.map do |token, index|
          property = properties[index] || properties.last
          next token.value unless property

          if property['type'] == 'array'
            item(token, property['items'] || {})
          elsif property['x-rest'] && index >= properties.size - 1
            string(token)
          else
            coerce(token, property)
          end
        end
      end

      # An item of a repeating argument. A bracketed command's list stays together, as a list of
      # its own, so `.learn Yo ho [quotes]` gets `["Yo", "ho", ["First.", "Second."]]`.
      def item(token, property)
        return coerce(token, property) unless token.value.is_a?(Array)

        token.value.flatten.map { |value| coerce(text_token(value), property) }
      end

      def coerce(token, property)
        value = token.value

        case property['type']
        when 'string' then string(token)
        when 'integer' then value.is_a?(String) && INTEGER.match?(value) ? value.to_i : value
        when 'number'
          if value.is_a?(String) && NUMBER.match?(value)
            value.include?('.') ? value.to_f : value.to_i
          else
            value
          end
        when 'array'
          Array(value).map { |item| coerce(text_token(item), property['items'] || {}) }
        else value
        end
      end

      # A number typed where text goes is the text as typed, so `007` stays `007`
      def string(token)
        token.value.is_a?(Numeric) && token.text ? token.text : token.value
      end

      def text_token(value)
        Evaluator::Token.new(value:, text: value.to_s, word: false)
      end

      def short_names
        @short_names ||= @signature.options.each_with_object({}) do |(name, property), shorts|
          shorts[property['x-short']] = name if property['x-short']
        end
      end
    end
  end
end
