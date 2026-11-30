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

  def test_shows_usage_with_options_first
    signature = Signature.new('type' => 'object', 'properties' => {
      'all' => { 'type' => 'boolean', 'x-short' => 'a' },
      'dry_run' => { 'type' => 'boolean' },
      'units' => { 'type' => 'string', 'enum' => %w(metric imperial) },
      'count' => { 'type' => 'integer', 'x-position' => 0 },
      'place' => { 'type' => 'string', 'x-position' => 1, 'x-rest' => true }
    }, 'required' => %w(count))

    assert_equal 'weather [-a|--all] [--dry-run] [--units <metric|imperial>] <count> [place...]',
      signature.usage('weather')
  end

  def test_shows_a_repeating_argument_in_usage
    signature = Signature.new('type' => 'object', 'properties' => {
      'nicks' => { 'type' => 'array', 'items' => { 'type' => 'string' }, 'x-position' => 0 },
    }, 'required' => %w(nicks))

    assert_equal 'hi5 <nicks...>', signature.usage('hi5')
    assert_equal 'roll [-s|--sides <4|6|20>]', Signature.new('properties' => {
      'sides' => { 'type' => 'integer', 'enum' => [4, 6, 20], 'x-short' => 's' }
    }).usage('roll')
  end

  # fal's signature, roughly, as in the design doc
  FAL = {
    'type' => 'object',
    'properties' => { 'verbose' => { 'type' => 'boolean', 'x-short' => 'v' } },
    'x-subcommands' => {
      'generate' => {
        'description' => 'Generate an image',
        'x-aliases' => %w(gen g),
        'type' => 'object',
        'properties' => {
          'model' => { 'type' => 'string', 'x-short' => 'm' },
          'prompt' => { 'type' => 'string', 'x-position' => 0, 'x-rest' => true }
        },
        'required' => %w(prompt)
      },
      'models' => { 'description' => 'List the models you can use with --model' },
      'loras' => {}
    },
    'x-fallback' => 'generate'
  }.freeze

  def test_reads_subcommands
    signature = Signature.new(FAL)

    assert_predicate signature, :subcommands?
    refute_predicate @signature, :subcommands?
    assert_equal %w(generate models loras), signature.subcommands.keys
    assert_equal %w(gen g), signature.subcommands['generate'].aliases
    assert_equal 'Generate an image', signature.subcommands['generate'].description
    assert_equal 'generate', signature.fallback
    refute_predicate signature, :abbreviations?
    assert_predicate Signature.new('x-abbreviations' => true), :abbreviations?
  end

  def test_calls_a_subcommand_with_the_top_level_options
    generate = Signature.new(FAL).subcommand(:generate)

    assert_equal %w(verbose model), generate.options.keys
    assert_equal %w(prompt), generate.positionals.keys
    assert_equal %w(prompt), generate.required
    assert_equal({ 'prompt' => 'a horse', 'verbose' => true },
      generate.bind(args: ['a horse'], options: { verbose: true }).values)
    assert_nil Signature.new(FAL).subcommand('nope')
    assert_equal %w(verbose), Signature.new(FAL).subcommand('loras').options.keys
  end

  def test_calls_main_rb_without_the_subcommands
    main = Signature.new(FAL).main

    refute_predicate main, :subcommands?
    assert_equal %w(verbose), main.options.keys
    assert_equal({ 'type' => 'object', 'properties' => { 'verbose' => { 'type' => 'boolean' } } },
      main.to_json_schema)
  end

  def test_lists_subcommands_in_usage
    assert_equal <<~USAGE.chomp, Signature.new(FAL).usage('fal')
      fal [-v|--verbose] [subcommand]
      fal generate|gen|g [-m|--model <model>] <prompt...> — Generate an image (default)
      fal models — List the models you can use with --model
      fal loras
    USAGE
  end

  def test_requires_a_subcommand_in_usage_without_a_fallback
    signature = Signature.new('x-subcommands' => { 'start' => {}, 'stop' => {} })

    assert_equal "server <subcommand>\nserver start\nserver stop", signature.usage('server')
  end

  def test_starts_usage_with_main_rb_when_it_is_the_fallback
    signature = Signature.new('properties' => {
      'place' => { 'type' => 'string', 'x-position' => 0 }
    }, 'x-subcommands' => { 'set' => {} }, 'x-fallback' => 'main.rb')

    assert_equal "location [place]\nlocation set", signature.usage('location')
  end

  def test_shows_one_subcommand_s_usage_with_the_top_level_options
    assert_equal 'fal generate [-v|--verbose] [-m|--model <model>] <prompt...>',
      Signature.new(FAL).usage('fal', subcommand: 'generate')
    assert_nil Signature.new(FAL).usage('fal', subcommand: 'nope')
  end
end
