# frozen_string_literal: true

require 'test_helper'

class SignatureTest < Minitest::Test
  include ChatCommandSyntaxHelpers

  TOPIC = {
    '$schema' => 'https://blolol.com/schemas/command-signature/v1.json',
    type: 'object',
    properties: {
      text: { 'type' => 'string', 'x-position' => 0, 'x-rest' => true },
      append: { 'type' => 'boolean', 'x-short' => 'a' },
      count: { 'type' => 'integer', 'minimum' => 1, 'default' => 1 }
    },
    required: %w(text)
  }.freeze

  def setup
    @signature = Signature.new(TOPIC)
  end

  def test_reads_positional_arguments_in_order_and_options
    signature = Signature.new('properties' => {
      'b' => { 'x-position' => 1 }, 'opt' => {}, 'a' => { 'x-position' => 0 }
    })

    assert_equal %w(a b), signature.positionals.keys
    assert_equal %w(opt), signature.options.keys
    assert_equal %w(text), @signature.required
  end

  def test_is_a_plain_json_schema_without_chat_syntax
    assert_equal({
      'type' => 'object',
      'properties' => {
        'text' => { 'type' => 'string' },
        'append' => { 'type' => 'boolean' },
        'count' => { 'type' => 'integer', 'minimum' => 1, 'default' => 1 }
      },
      'required' => %w(text)
    }, @signature.to_json_schema)
  end

  def test_names_positional_arguments_takes_the_rest_of_the_line_and_fills_in_defaults
    arguments = @signature.bind(args: %w(Welcome to #perkele), options: { append: true })

    assert_predicate arguments, :valid?, arguments.errors.inspect
    assert_equal({ 'text' => 'Welcome to #perkele', 'append' => true, 'count' => 1 },
      arguments.values)
  end

  def test_points_errors_at_the_arguments_they_are_about
    arguments = @signature.bind(args: [], options: { 'count' => 0, 'text' => 'Hi', 'nope' => 1 })
    pointers = arguments.errors.map { it[:pointer] }

    refute_predicate arguments, :valid?
    assert_includes pointers, '/options/count'
    assert_includes pointers, '/options/text'
    assert_includes pointers, '' # text is required
  end

  def test_rejects_extra_positional_arguments
    signature = Signature.new('type' => 'object',
      'properties' => { 'place' => { 'type' => 'string', 'x-position' => 0 } })

    assert_equal [{ pointer: '/args/1', detail: 'takes at most 1 argument' }],
      signature.bind(args: %w(Seattle Tacoma)).errors
    assert_equal 'takes at most 0 arguments',
      Signature.new('type' => 'object').bind(args: %w(x)).errors.first[:detail]
  end

  def test_collects_extra_arguments_in_a_repeating_last_argument
    signature = Signature.new('type' => 'object', 'properties' => {
      'places' => { 'type' => 'array', 'items' => { 'type' => 'string' }, 'x-position' => 0 }
    })

    assert_equal({ 'places' => %w(Seattle Tacoma) },
      signature.bind(args: %w(Seattle Tacoma)).values)
  end

  def test_does_not_check_formats
    signature = Signature.new('type' => 'object',
      'properties' => { 'wait' => { 'type' => 'string', 'format' => 'duration' } })

    assert_predicate signature.bind(options: { 'wait' => '5m' }), :valid?
  end
end
