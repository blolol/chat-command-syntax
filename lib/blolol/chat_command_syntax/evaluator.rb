# frozen_string_literal: true

require 'json'

module Blolol
  module ChatCommandSyntax
    #
    # Turns parsed arguments (Syntax) into values. Each `[command args]` calls the block with the
    # command's name and its argument nodes, which the block evaluates itself before it runs the
    # command, so brackets run innermost first, as in v2. The block returns the result.
    #
    # Values are what JSON can hold, so they fit an invocation record and the runner: a regexp
    # stays as written (`/a+/i`), which plain text commands' --find already understands.
    #
    class Evaluator
      class InvalidName < StandardError; end

      # An argument's value, the text it was typed as, when it's a word or a number, and whether it
      # was a bare word, which is the only kind of argument that can be an option, like `--count`
      Token = Data.define(:value, :text, :word) do
        def word?
          word
        end
      end

      # A command's result, spliced into a double-quoted string: a list's items with spaces
      # between them, and a Hash as JSON
      def self.text(value)
        case value
        when String then value
        when Array then value.flatten.map { |item| text(item) }.join(' ')
        when Hash then value.to_json
        else value.to_s
        end
      end

      def initialize(&call)
        @call = call
      end

      def evaluate(nodes)
        nodes.map { |node| token(node) }
      end

      private

      def token(node)
        case node
        when Syntax::Word
          Token.new(value: node.value, text: node.value, word: true)
        when Syntax::Number
          Token.new(value: node.value, text: node.text, word: false)
        else
          Token.new(value: value(node), text: nil, word: false)
        end
      end

      def value(node)
        case node
        when Syntax::Word, Syntax::Number then node.value
        when Syntax::Pattern then node.text
        when Syntax::List then node.items.map { |item| value(item) }
        when Syntax::Call then @call.call(name(node), node.args)
        when Syntax::Quoted
          node.parts.map { |part| part.is_a?(String) ? part : self.class.text(value(part)) }.join
        end
      end

      # A command's name, which brackets can compute, as in `[[pick a b] args]`. A number typed as
      # a name, like `[420]`, is the name as typed.
      def name(call)
        name = call.name.is_a?(Syntax::Number) ? call.name.text : value(call.name)
        return name if name.is_a?(String) && name.match?(/\S/)

        raise InvalidName, "#{name.inspect} isn't a command's name"
      end
    end
  end
end
