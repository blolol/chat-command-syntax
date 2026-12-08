# frozen_string_literal: true

require 'test_helper'

class ResolverTest < Minitest::Test
  include ChatCommandSyntaxHelpers

  # Commands in memory, as command tests keep them
  class MemoryResolver < Resolver
    Command = Data.define(:name, :aliases, :previous_names, :regexes, :deleted)
    Trigger = Data.define(:command, :value, :priority)

    def initialize(commands)
      super()
      @commands = commands
    end

    private

    def active
      @commands.reject(&:deleted)
    end

    def find_by_name(name)
      active.find { it.name == name }
    end

    def find_by_alias(name)
      command = active.find { it.aliases.include?(name) }
      [command, name] if command
    end

    def find_by_previous_name(name)
      active.find { it.previous_names.include?(name) }
    end

    def regex_triggers
      @commands.flat_map { |command| command.regexes.map { Trigger.new(command:, **it) } }
        .sort_by { -it.priority }
        .filter_map { |trigger| (regexp = self.class.compile(trigger.value)) && [trigger, regexp] }
    end

    def regex_command(trigger)
      [trigger.command, trigger] unless trigger.command.deleted
    end
  end

  def setup
    @weather = command('weather', aliases: %w(w))
    @hot = command('hotness', previous_names: %w(n_hot), regexes: [['^(\d+)hot$', 10]])
    @hotter = command('hotter', regexes: [['^5hot$', 20], ['(', 30]])
    @resolver = MemoryResolver.new([@weather, @hot, @hotter])
  end

  def test_finds_a_command_by_its_name_then_an_alias_then_a_previous_name
    assert_match_of @weather, 'name', @resolver.resolve('weather')
    assert_match_of @weather, 'alias', @resolver.resolve('w')
    assert_match_of @hot, 'previous_name', @resolver.resolve('n_hot')
    assert_nil @resolver.resolve('')
    assert_nil @resolver.resolve(' ')
  end

  def test_prefers_a_name_to_an_alias
    shadow = command('w')
    resolver = MemoryResolver.new([@weather, shadow])

    assert_match_of shadow, 'name', resolver.resolve('w')
  end

  def test_tries_regex_triggers_by_priority_against_the_name
    match = @resolver.resolve('5hot')

    assert_match_of @hotter, 'name_regex', match
    assert_equal '^5hot$', match.trigger.value
    assert_equal '5hot', match.value
    assert_match_of @hot, 'name_regex', @resolver.resolve('6hot')
    assert_nil @resolver.resolve('5hot', regexes: false)
  end

  def test_stops_at_the_first_matching_regex_even_when_its_command_is_gone
    gone = command('gone', regexes: [['hot', 99]], deleted: true)

    assert_nil MemoryResolver.new([gone, @hot]).resolve('5hot')
  end

  def test_compiles_patterns_with_a_timeout
    assert_equal Resolver::REGEXP_TIMEOUT, Resolver.compile('a+').timeout
    assert_nil Resolver.compile('(')
  end

  def test_leaves_lookups_to_subclasses
    assert_raises(NotImplementedError) { Resolver.new.resolve('weather') }
  end

  private

  def command(name, aliases: [], previous_names: [], regexes: [], deleted: false)
    MemoryResolver::Command.new(name:, aliases:, previous_names:, deleted:,
      regexes: regexes.map { |value, priority| { value:, priority: } })
  end

  def assert_match_of(command, kind, match)
    assert_equal [command, kind], [match&.command, match&.kind]
  end
end
