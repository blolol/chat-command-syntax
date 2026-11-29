# frozen_string_literal: true

require 'strscan'

module Blolol
  module ChatCommandSyntax
    #
    # Parses the arguments of a command typed in chat, like `weather "New York" --units metric`,
    # into a tree of nodes, without running anything. Evaluator turns the tree into values, running
    # the commands in brackets.
    #
    # It's Wheaties v2's syntax (the Harby gem's Treetop grammar), parsed by hand:
    #
    # - Arguments are separated by spaces (only U+0020, as in v2).
    # - A word is a String. `\ ` is a space in it, and `\/` a slash.
    # - `"…"` (or `“…”`) is a String in which `[command args]` is run and its result spliced in.
    #   `\"` escapes a quote.
    # - `'…'` (or `‘…’`) is a String, as written. `\'` escapes a quote.
    # - `12`, `-3` and `4.5` are numbers. `/pattern/imx` is a regexp.
    # - `(a b c)` is a list. `[command args]` runs a command and is replaced by its result. Commands
    #   in brackets nest, and run innermost first.
    #
    # Unlike Harby, it never fails: anything that doesn't parse as one of these, like an unclosed
    # quote or bracket, a `/` that doesn't end a regexp (`/usr/bin`) or a stray `)` (`:)`), is part
    # of a word, so a typo never loses the whole line. Only a list or bracket's own closing
    # character ends a word inside it.
    #
    module Syntax
      # A word, as typed, and its value, with escapes applied. Words are the only arguments that can
      # be options, like `--count` (Arguments).
      Word = Data.define(:text, :value)

      # A quoted string. `parts` are Strings and, in double quotes, Calls.
      Quoted = Data.define(:parts)

      # A number, as typed, and its value, an Integer or a Float
      Number = Data.define(:text, :value)

      # A regexp, as typed (`/a+/i`), with its source and flags
      Pattern = Data.define(:text, :source, :flags) do
        # Its flags, as Regexp.new's options
        def options
          { 'i' => Regexp::IGNORECASE, 'm' => Regexp::MULTILINE, 'x' => Regexp::EXTENDED }
            .sum { |flag, bit| flags.include?(flag) ? bit : 0 }
        end
      end

      List = Data.define(:items)

      # `[name args…]`. The name is a node too, usually a Word, but it can be anything, even a Call.
      Call = Data.define(:name, :args)

      SPACE = ' '

      DOUBLE_QUOTES = %w(" “ ”).freeze
      SINGLE_QUOTES = %w(' ‘ ’).freeze

      NUMBER = /[-+]?(?:\d+(?:\.\d*)?|\.\d+)/
      PATTERN_FLAGS = /[imx]*/i

      # The arguments in `text`, as nodes
      def self.parse(text)
        Parser.new(text.to_s).parse
      end

      # Every Call in `nodes`, including ones nested in other nodes, innermost first
      def self.calls(nodes)
        Array(nodes).flat_map do |node|
          case node
          when Call then [*calls([node.name, *node.args]), node]
          when List then calls(node.items)
          when Quoted then calls(node.parts.grep(Call))
          else []
          end
        end
      end

      # The name a Call names, when it's written as a word, number or quoted string without commands
      # in it, or nil when it can only be known by running something
      def self.literal_name(call)
        case (name = call.name)
        when Word then name.value
        when Number then name.text
        when Quoted then name.parts.join if name.parts.none?(Call)
        end
      end

      # A recursive descent parser. Each method that parses a kind of node returns nil, and leaves
      # the position where it was, when the text there isn't one, so the caller can try another
      # kind, or treat it as part of a word, as Harby's grammar (a PEG) did.
      class Parser
        def initialize(text)
          @scanner = StringScanner.new(text)
        end

        def parse
          arguments(closer: nil)
        end

        private

        # Arguments up to `closer` (`]` or `)`), or the end of the text when there's no closer. The
        # caller consumes the closer.
        def arguments(closer:)
          nodes = []

          loop do
            @scanner.skip(/ +/)
            break if @scanner.eos? || (closer && char == closer)

            nodes << (structured(closer:) || word(closer:))
          end

          nodes
        end

        # Anything but a word, as long as it ends where an argument can end. `[a]b` or `"a"b` is a
        # word, not a call or a string followed by more.
        def structured(closer:)
          start = @scanner.pos

          %i(call list quoted number pattern).each do |kind|
            node = send(kind)
            return node if node && at_boundary?(closer)

            @scanner.pos = start
          end

          nil
        end

        def at_boundary?(closer)
          @scanner.eos? || char == SPACE || (closer && char == closer)
        end

        # The character at the position, or `offset` characters after it
        def char(offset = 0)
          @scanner.check(/.{#{offset}}(.)/m) && @scanner[1]
        end

        def call
          group('[', ']') { |nodes| Call.new(name: nodes.first, args: nodes.drop(1)) if nodes.any? }
        end

        def list
          group('(', ')') { |nodes| List.new(items: nodes) if nodes.any? }
        end

        # Parses arguments between `opener` and `closer`, and builds a node from them with the
        # block, which can return nil to reject them
        def group(opener, closer)
          return unless char == opener

          start = @scanner.pos
          @scanner.getch
          nodes = arguments(closer:)

          if char == closer
            @scanner.getch
            node = yield(nodes)
          end

          @scanner.pos = start unless node
          node
        end

        def quoted
          if DOUBLE_QUOTES.include?(char)
            quoted_string(DOUBLE_QUOTES, calls: true)
          elsif SINGLE_QUOTES.include?(char)
            quoted_string(SINGLE_QUOTES, calls: false)
          end
        end

        # A string between any two of `quotes`, which needn't match, as in v2. With `calls` (double
        # quotes), `[command args]` is a Call; a `[` that doesn't start one is just a character.
        def quoted_string(quotes, calls:)
          start = @scanner.pos
          @scanner.getch
          parts = []
          text = +''

          until @scanner.eos?
            if quotes.include?(char)
              @scanner.getch
              parts << text unless text.empty?
              return Quoted.new(parts:)
            elsif char == '\\' && quotes.include?(char(1))
              @scanner.getch
              text << @scanner.getch
            elsif calls && (node = call)
              parts << text unless text.empty?
              parts << node
              text = +''
            else
              text << @scanner.getch
            end
          end

          # It was never closed, so it's part of a word
          @scanner.pos = start
          nil
        end

        def number
          text = @scanner.scan(NUMBER)
          Number.new(text:, value: text.include?('.') ? text.to_f : text.to_i) if text
        end

        # `/source/flags`. `\/` doesn't end it, and an empty one (`//`) isn't one.
        def pattern
          return unless char == '/'

          start = @scanner.pos
          @scanner.getch
          source = +''

          until @scanner.eos?
            current = @scanner.getch

            if current == '\\' && !@scanner.eos?
              source << current << @scanner.getch
            elsif current == '/'
              break if source.empty?

              flags = @scanner.scan(PATTERN_FLAGS).downcase.chars.uniq.sort.join
              text = @scanner.string.byteslice(start...@scanner.pos)
              return Pattern.new(text:, source:, flags:)
            else
              source << current
            end
          end

          @scanner.pos = start
          nil
        end

        # Everything up to a space, or the closer of the list or call it's in. Whatever didn't parse
        # as something else ends up here.
        def word(closer:)
          start = @scanner.pos
          value = +''

          until at_boundary?(closer)
            if @scanner.skip(/\\ /)
              value << SPACE
            elsif @scanner.skip(%r{\\/})
              value << '/'
            else
              value << @scanner.getch
            end
          end

          Word.new(text: @scanner.string.byteslice(start...@scanner.pos), value:)
        end
      end
    end
  end
end
