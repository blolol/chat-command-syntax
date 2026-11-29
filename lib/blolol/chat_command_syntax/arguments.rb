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
    class Arguments
      Result = Data.define(:args, :options, :values, :errors) do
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

      def initialize(tokens, schema, positionals:)
        @tokens = tokens
        @signature = Signature.new(schema) if schema
        @positionals = positionals
      end

      def bind
        return Result.new(args: @tokens.map(&:value), options: {}, values: nil, errors: []) unless
          @signature

        errors = []
        arg_tokens, options = split(errors)
        args = @positionals ? positional_values(arg_tokens) : []
        bound = @signature.bind(args:, options:)
        Result.new(args:, options:, values: bound.values, errors: errors + bound.errors)
      end

      private

      def split(errors)
        tokens = @tokens.dup
        args = []
        options = {}

        until tokens.empty?
          token = tokens.shift
          flag = token.value if token.word?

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
            coerce(token, property['items'] || {})
          elsif property['x-rest'] && index >= properties.size - 1
            string(token)
          else
            coerce(token, property)
          end
        end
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
