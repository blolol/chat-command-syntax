# frozen_string_literal: true

require 'test_helper'

class MessageTest < Minitest::Test
  include ChatCommandSyntaxHelpers

  BOT_ID = '435880338569519999'

  def test_finds_a_command_and_its_arguments_after_the_prefix
    assert_equal invocation('weather', 'Seattle --units metric'),
      parse('.weather Seattle --units metric')
    assert_equal invocation('5hot', ''), parse('.5hot')
    assert_equal invocation('s/foo/bar/', ''), parse('.s/foo/bar/')
    assert_equal invocation('echo', "one\ntwo"), parse(".echo one\ntwo")
  end

  def test_runs_a_command_with_the_debug_prefix_as_a_debug_invocation
    assert_equal invocation('weather', 'Seattle', debug: true), parse('!weather Seattle')
  end

  def test_does_not_mistake_punctuation_for_a_command
    assert_nil parse('...')
    assert_nil parse('. foo')
    assert_nil parse('.!foo')
    assert_nil parse('!.foo')
    assert_nil parse('Hello world!')
  end

  def test_ignores_events_without_text
    assert_nil Message.parse({ 'type' => 'join' }, nick: 'Wheaties')
  end

  def test_finds_an_assignment_addressed_to_wheaties_by_name
    assert_equal assignment('foo', 'bar'), parse('Wheaties: foo is bar')
    assert_equal assignment('foo', 'bar is baz'), parse('wheaties:foo is bar is baz')
    assert_equal assignment('HORSE', '[weather Seattle]'),
      parse('Wheaties: HORSE is [weather Seattle]')
  end

  def test_only_finds_assignments_addressed_to_wheaties
    assert_nil parse('Doolan: foo is bar')
    assert_nil parse('Wheaties: hello')
    assert_nil parse('foo is bar')
  end

  def test_finds_an_assignment_that_mentions_wheaties_on_discord
    event = mention('@Wheaties foo is bar')

    assert_equal assignment('foo', 'bar'),
      Message.parse(event, nick: 'Wheaties', discord_user_id: BOT_ID)
    assert_nil Message.parse(event, nick: 'Wheaties')
    assert_nil Message.parse(event, nick: 'Wheaties', discord_user_id: '')
    assert_nil Message.parse(mention('@Wheaties foo is bar', id: '1'), nick: 'Wheaties',
      discord_user_id: BOT_ID)
    assert_nil Message.parse(event.merge('server' => { 'platform' => 'irc' }), nick: 'Wheaties',
      discord_user_id: BOT_ID)
  end

  private

  def parse(content)
    Message.parse({ 'server' => { 'platform' => 'irc' }, 'content' => content }, nick: 'Wheaties')
  end

  def invocation(name, arguments, debug: false)
    Message::Invocation.new(name:, arguments:, debug:)
  end

  def assignment(name, value)
    Message::Assignment.new(name:, value:)
  end

  def mention(content, id: BOT_ID)
    {
      'server' => { 'platform' => 'discord' },
      'content' => content,
      'formatted' => [
        { 'text' => '@Wheaties', 'mention' => { 'platform' => 'discord', 'id' => id } },
        { 'text' => content.delete_prefix('@Wheaties') }
      ]
    }
  end
end
