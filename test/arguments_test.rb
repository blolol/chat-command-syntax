# frozen_string_literal: true

require 'test_helper'

class ArgumentsTest < Minitest::Test
  include ChatCommandSyntaxHelpers

  SIGNATURE = {
    'type' => 'object',
    'properties' => {
      'place' => { 'type' => 'string', 'x-position' => 0, 'x-rest' => true },
      'units' => { 'type' => 'string', 'enum' => %w(metric imperial), 'x-short' => 'u' },
      'days' => { 'type' => 'integer' },
      'verbose' => { 'type' => 'boolean', 'x-short' => 'v' }
    },
    'required' => %w(place)
  }.freeze

  # Like plain text commands' built-in options
  OPTIONS_ONLY = {
    'type' => 'object',
    'properties' => {
      'count' => { 'type' => 'integer', 'minimum' => 1, 'x-short' => 'c' },
      'find' => { 'type' => 'string', 'x-short' => 'f' }
    },
    'additionalProperties' => false
  }.freeze

  def test_splits_options_from_arguments_anywhere_in_the_line
    result = bind('--units metric New -v York --days=3', SIGNATURE)

    assert_predicate result, :valid?
    assert_equal ['New', 'York'], result.args
    assert_equal({ 'units' => 'metric', 'verbose' => true, 'days' => 3 }, result.options)
    assert_equal({ 'place' => 'New York', 'units' => 'metric', 'verbose' => true, 'days' => 3 },
      result.values)
  end

  def test_reads_booleans_given_a_value
    assert_equal false, bind('x --verbose=no', SIGNATURE).options['verbose']
    assert_equal true, bind('x --verbose=yes', SIGNATURE).options['verbose']
  end

  def test_treats_everything_after_double_dash_as_arguments
    assert_equal ['--units', 'x'], bind('-- --units x', SIGNATURE).args
  end

  def test_does_not_treat_quoted_text_as_an_option
    result = bind('"--units" metric', SIGNATURE)

    assert_equal ['--units', 'metric'], result.args
    assert_empty result.options
  end

  def test_keeps_numbers_as_typed_where_the_signature_wants_text
    assert_equal '007 9.50', bind('007 9.50', SIGNATURE).values['place']
  end

  def test_converts_text_to_numbers_where_the_signature_wants_them
    assert_equal 3, bind('x --days "3"', SIGNATURE).options['days']
  end

  def test_explains_unknown_options_missing_values_and_what_the_signature_rejects
    result = bind('Seattle --wind -x --days', SIGNATURE)
    details = result.errors.map { it[:detail] }

    refute_predicate result, :valid?
    assert_includes details, "--wind isn't an option"
    assert_includes details, "-x isn't an option"
    assert_includes details, '--days needs a value'
    refute_predicate bind('Seattle --units kelvin', SIGNATURE), :valid?
    refute_predicate bind('--units metric', SIGNATURE), :valid?
  end

  def test_ignores_positional_arguments_when_told_to_as_plain_text_commands_do
    result = bind('foo bar -c 2 --find /x/i', OPTIONS_ONLY, positionals: false)

    assert_predicate result, :valid?
    assert_empty result.args
    assert_equal({ 'count' => 2, 'find' => '/x/i' }, result.options)
  end

  def test_passes_every_argument_through_for_a_command_without_a_signature
    result = bind('foo --bar 3 (a b)', nil)

    assert_predicate result, :valid?
    assert_equal ['foo', '--bar', 3, %w(a b)], result.args
    assert_empty result.options
    assert_nil result.values
  end

  def test_reads_a_number_after_an_option_as_an_argument
    result = bind('-v 5 --units metric 7', SIGNATURE)

    assert_predicate result, :valid?, result.errors.inspect
    assert_equal({ 'place' => '5 7', 'verbose' => true, 'units' => 'metric' }, result.values)
  end

  REPEATING = {
    'type' => 'object',
    'properties' => {
      'brain' => { 'type' => 'string', 'x-short' => 'b' },
      'things' => { 'type' => 'array', 'items' => { 'type' => 'string' }, 'x-position' => 0 }
    }
  }.freeze

  def test_keeps_a_bracketed_list_together_in_a_repeating_argument
    nodes = Syntax.parse('Yo 007 [quotes] -b foo more')
    tokens = Evaluator.new { ['First quote.', ['Second', 42]] }.evaluate(nodes)
    result = Arguments.bind(tokens, REPEATING)

    assert_predicate result, :valid?, result.errors.inspect
    assert_equal ['Yo', '007', ['First quote.', 'Second', '42'], 'more'], result.values['things']
    assert_equal 'foo', result.values['brain']
  end

  def test_still_refuses_a_bracketed_list_where_one_word_goes
    schema = { 'type' => 'object',
      'properties' => { 'nick' => { 'type' => 'string', 'x-position' => 0 } } }
    tokens = Evaluator.new { %w(a b) }.evaluate(Syntax.parse('[nicks]'))

    refute_predicate Arguments.bind(tokens, schema), :valid?
  end

  private

  def bind(text, schema, positionals: true)
    Arguments.bind(tokens(text), schema, positionals:)
  end
end
