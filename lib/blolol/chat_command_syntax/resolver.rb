# frozen_string_literal: true

module Blolol
  module ChatCommandSyntax
    #
    # Finds the command a name typed in chat refers to, and how it got there (an invocation's
    # trigger kind): its name, a chat alias, a name it had before a rename, or else the first name
    # pattern (`name_regex`) trigger, by priority, whose pattern matches it, as v2 matched regex
    # commands against the name after the prefix (`.5hot` reaches `^(\d+)hot$`). Assignments don't
    # try patterns.
    #
    # This class is the order. Where commands come from is up to a subclass, which implements the
    # lookups below: blolol-web's dispatcher finds them in Postgres, and command tests in their own
    # set of commands. Commands and triggers are whatever the subclass's objects are.
    #
    class Resolver
      Match = Data.define(:command, :kind, :value, :trigger)

      # Users' patterns run where chat is parsed, so a slow one gives up rather than holding up
      # chat
      REGEXP_TIMEOUT = 1.0

      # A regex trigger's pattern, compiled with the timeout, or nil when it isn't a valid regexp
      def self.compile(pattern)
        Regexp.new(pattern, timeout: REGEXP_TIMEOUT)
      rescue RegexpError
        nil
      end

      def resolve(name, regexes: true)
        name = name.to_s
        return if name.match?(/\A[[:space:]]*\z/)

        by_name(name) || by_alias(name) || by_previous_name(name) || (by_regex(name) if regexes)
      end

      private

      # The command named `name`, or nil
      def find_by_name(name)
        raise NotImplementedError, "#{self.class} must find commands by name"
      end

      # The command with the chat alias `name`, and the alias's trigger, or nil
      def find_by_alias(name)
        raise NotImplementedError, "#{self.class} must find commands by alias"
      end

      # The command that was named `name` before a rename, or nil
      def find_by_previous_name(name)
        raise NotImplementedError, "#{self.class} must find commands by previous name"
      end

      # Every regex trigger, by priority, as [trigger, compiled pattern] pairs (Resolver.compile).
      # The trigger can be anything regex_command takes, like an ID.
      def regex_triggers
        []
      end

      # The command a regex trigger from regex_triggers belongs to, and the trigger, or nil when it
      # no longer has one
      def regex_command(trigger)
        raise NotImplementedError, "#{self.class} must find regex triggers' commands"
      end

      def by_name(name)
        command = find_by_name(name)
        Match.new(command:, kind: 'name', value: name, trigger: nil) if command
      end

      def by_alias(name)
        command, trigger = find_by_alias(name)
        Match.new(command:, kind: 'alias', value: name, trigger:) if command
      end

      def by_previous_name(name)
        command = find_by_previous_name(name)
        Match.new(command:, kind: 'previous_name', value: name, trigger: nil) if command
      end

      # The first regex trigger that matches decides, even when its command is gone, as it did in
      # the dispatcher
      def by_regex(name)
        trigger, _regexp = regex_triggers.find do |_trigger, regexp|
          regexp.match?(name)
        rescue Regexp::TimeoutError
          false
        end
        return unless trigger

        command, trigger = regex_command(trigger)
        Match.new(command:, kind: 'name_regex', value: name, trigger:) if command
      end
    end
  end
end
