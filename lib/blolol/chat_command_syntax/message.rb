# frozen_string_literal: true

module Blolol
  module ChatCommandSyntax
    #
    # What a chat message asks Wheaties to do, if anything:
    #
    # - An Invocation starts with a prefix and a command's name, like `.weather Seattle`. The `!`
    #   prefix runs it as a debug invocation, which says more when it fails.
    # - An Assignment addresses Wheaties by name, like `Wheaties: foo is bar`, or, on Discord, by
    #   mentioning it, like `@Wheaties foo is bar`, and adds a line to a plain text command.
    #
    # Anything else is a plain message, which triggers `message` event commands.
    #
    module Message
      Invocation = Data.define(:name, :arguments, :debug)
      Assignment = Data.define(:name, :value)

      PREFIX = '.'
      DEBUG_PREFIX = '!'

      # A prefix, then a name that doesn't start with another prefix, so `...` and `.!` aren't
      # commands, then the arguments, as in v2
      INVOCATION = /\A(?<prefix>[.!])(?<name>[^.!\s]\S*)(?:\s+(?<arguments>.*))?\z/m

      # `name is value`, after the address. The name is the shortest word before ` is `, so a
      # value can say "is" too.
      ASSIGNMENT = /\A(?<name>\S+?)\s+is\s+(?<value>.*)\z/im

      # `event` is a chat event (blolol/chat-events), as a Hash with String keys. `nick` is
      # Wheaties' name in chat, and `discord_user_id` its Discord user's ID, when it's known.
      def self.parse(event, nick:, discord_user_id: nil)
        content = event['content']
        return unless content.is_a?(String)

        if (match = INVOCATION.match(content))
          Invocation.new(name: match[:name], arguments: match[:arguments].to_s,
            debug: match[:prefix] == DEBUG_PREFIX)
        elsif (request = addressed(event, content, nick:, discord_user_id:)) &&
            (match = ASSIGNMENT.match(request))
          Assignment.new(name: match[:name], value: match[:value].strip)
        end
      end

      # What follows Wheaties' name and a colon, or a mention of it on Discord, or nil when the
      # message isn't addressed to it
      def self.addressed(event, content, nick:, discord_user_id:)
        prefix = /\A#{Regexp.escape(nick)}:\s*/i
        return content.sub(prefix, '') if content.match?(prefix)
        return if discord_user_id.to_s.strip.empty?
        return unless event.dig('server', 'platform') == 'discord'

        # The relay writes a mention into `content` as `@Name`, and marks it in `formatted`
        first = Array(event['formatted']).first
        return unless first.is_a?(Hash) && first.dig('mention', 'id') == discord_user_id.to_s

        text = first['text'].to_s
        content.delete_prefix(text).sub(/\A[:,]?\s*/, '') if content.start_with?(text)
      end
      private_class_method :addressed
    end
  end
end
