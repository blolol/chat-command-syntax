# frozen_string_literal: true

require 'test_helper'

# Subcommands, as chat calls them (Arguments) and code does (Signature#target), with signatures
# for v2 commands ported to the new API. Each invocation in their v2 usage lines resolves as it did.
class SubcommandsTest < Minitest::Test
  include ChatCommandSyntaxHelpers

  # fal dispatched by hand in v2, with aliases and a fallback where any other first word is a
  # prompt for generate
  FAL = {
    'type' => 'object',
    'properties' => {},
    'x-subcommands' => {
      'generate' => {
        'description' => 'Generate an image',
        'x-aliases' => %w(gen g),
        'type' => 'object',
        'properties' => {
          'model' => { 'type' => 'string', 'x-short' => 'm' },
          'loras' => { 'type' => 'string', 'x-short' => 'l' },
          'nsfw' => { 'type' => 'boolean', 'x-short' => 'n' },
          'to' => { 'type' => 'string', 'format' => 'channel' },
          'debug' => { 'type' => 'boolean', 'x-short' => 'd' },
          'prompt' => { 'type' => 'string', 'x-position' => 0, 'x-rest' => true }
        },
        'required' => %w(prompt)
      },
      'models' => { 'description' => 'List the models you can use with --model' },
      'loras' => { 'description' => 'List the LoRAs you can use with --loras' }
    },
    'x-fallback' => 'generate'
  }.freeze

  # minecraft falls back to status, which takes no arguments, so it can abbreviate, which also
  # makes its help's `minecraft backup` work
  MINECRAFT = {
    'type' => 'object',
    'properties' => {},
    'x-subcommands' => {
      'status' => { 'description' => 'Show the servers’ status' },
      'stacks' => {
        'type' => 'object',
        'properties' => {
          'stack_size' => { 'type' => 'integer', 'minimum' => 1, 'default' => 64,
            'x-short' => 's' },
          'items' => { 'type' => 'integer', 'minimum' => 1, 'x-position' => 0 }
        },
        'required' => %w(items)
      },
      'backups' => {
        'type' => 'object',
        'properties' => {
          'shorten' => { 'type' => 'boolean', 'default' => true },
          'server' => { 'type' => 'string', 'x-position' => 0 }
        }
      }
    },
    'x-fallback' => 'status',
    'x-abbreviations' => true
  }.freeze

  # location's main.rb shows your location
  LOCATION = {
    'type' => 'object',
    'properties' => {},
    'x-subcommands' => {
      'save' => {
        'type' => 'object',
        'properties' => {
          'location_name' => { 'type' => 'string', 'x-position' => 0, 'x-rest' => true }
        },
        'required' => %w(location_name)
      },
      'clear' => {}
    },
    'x-fallback' => 'main.rb'
  }.freeze

  # gen has no fallback
  GEN = {
    'type' => 'object',
    'properties' => {},
    'x-subcommands' => %w(castle city color country cuss place region seed town village world)
      .to_h do |type|
        [type, { 'type' => 'object', 'properties' => {
          'count' => { 'type' => 'integer', 'minimum' => 1, 'x-position' => 0 }
        } }]
      end
  }.freeze

  def test_runs_fal_s_subcommands_by_name_and_alias
    %w(generate gen g).each do |name|
      result = bind("#{name} -m flux a horse", FAL)

      assert_predicate result, :valid?, result.errors.inspect
      assert_equal 'generate', result.subcommand
      assert_equal({ 'model' => 'flux', 'prompt' => 'a horse' }, result.values)
    end

    assert_equal 'models', bind('models', FAL).subcommand
    assert_equal 'loras', bind('loras', FAL).subcommand
  end

  def test_falls_back_to_generate_with_every_argument
    result = bind('a horse --nsfw', FAL)
    assert_nil result.subcommand_word
    assert_equal 'gen', bind('gen a horse', FAL).subcommand_word

    assert_predicate result, :valid?
    assert_equal 'generate', result.subcommand
    assert_equal({ 'prompt' => 'a horse', 'nsfw' => true }, result.values)
    assert_equal 'generate', bind('"models"', FAL).subcommand # only a bare word is a subcommand
    assert_equal({ 'prompt' => 'models' }, bind('-- models', FAL).values)
  end

  def test_lets_an_option_before_the_subcommand_consume_its_value
    result = bind('-m models gen a horse', FAL)

    assert_predicate result, :valid?
    assert_equal 'generate', result.subcommand
    assert_equal({ 'model' => 'models', 'prompt' => 'a horse' }, result.values)
  end

  def test_checks_the_chosen_subcommand_s_arguments
    result = bind('gen', FAL)

    refute_predicate result, :valid?
    assert_equal 'generate', result.subcommand
    assert_equal 'takes at most 0 arguments', bind('models extra', FAL).errors.first[:detail]
  end

  def test_runs_minecraft_s_subcommands_with_abbreviations
    assert_equal ['status', {}], subcommand_and_values('', MINECRAFT)
    assert_equal ['status', {}], subcommand_and_values('status', MINECRAFT)
    assert_equal ['stacks', { 'items' => 100, 'stack_size' => 16 }],
      subcommand_and_values('stacks -s 16 100', MINECRAFT)
    assert_equal ['backups', { 'server' => 'survival', 'shorten' => false }],
      subcommand_and_values('backup --shorten=no survival', MINECRAFT)
    assert_equal ['stacks', { 'items' => 3, 'stack_size' => 64 }],
      subcommand_and_values('stac 3', MINECRAFT)
  end

  def test_gives_the_fallback_s_usage_error_for_unknown_words
    result = bind('nope', MINECRAFT)

    refute_predicate result, :valid?
    assert_equal 'status', result.subcommand
    assert_equal '/args/0', result.errors.first[:pointer]
  end

  def test_lists_the_subcommands_an_ambiguous_prefix_could_be
    result = bind('s 3', MINECRAFT)

    refute_predicate result, :valid?
    assert_nil result.subcommand
    assert_equal [{ pointer: '/subcommand', detail: '“s” could be status or stacks',
      reason: :ambiguous }], result.errors
  end

  def test_only_abbreviates_names
    signature = MINECRAFT.merge('x-subcommands' => MINECRAFT['x-subcommands'].merge(
      'status' => { 'x-aliases' => %w(st) }
    ))

    assert_equal 'status', bind('st', signature).subcommand
    assert_equal 'stacks', bind('stac 1', signature).subcommand
    assert_equal 'status', bind('stac', MINECRAFT.merge('x-abbreviations' => false)).subcommand
  end

  def test_falls_back_to_location_s_main_rb
    assert_equal [nil, {}], subcommand_and_values('', LOCATION)
    assert_equal ['save', { 'location_name' => 'Seattle, WA' }],
      subcommand_and_values('save Seattle, WA', LOCATION)
    assert_equal ['clear', {}], subcommand_and_values('clear', LOCATION)

    result = bind('Seattle', LOCATION)
    refute_predicate result, :valid?
    assert_nil result.subcommand
  end

  def test_needs_one_of_gen_s_subcommands
    assert_equal ['city', { 'count' => 3 }], subcommand_and_values('city 3', GEN)
    assert_equal ['world', {}], subcommand_and_values('World', GEN)
    assert_equal [{ pointer: '/subcommand', detail: 'needs a subcommand', reason: :missing }],
      bind('', GEN).errors
    assert_equal [{ pointer: '/subcommand', detail: "“planet” isn't a subcommand",
      reason: :unknown }], bind('planet 2', GEN).errors
  end

  def test_takes_top_level_options_before_or_after_the_subcommand
    verbose = { 'type' => 'boolean', 'x-short' => 'v' }
    signature = GEN.merge('properties' => { 'verbose' => verbose })

    assert_equal ['city', { 'count' => 2, 'verbose' => true }],
      subcommand_and_values('-v city 2', signature)
    assert_equal ['city', { 'count' => 2, 'verbose' => true }],
      subcommand_and_values('city 2 --verbose', signature)
  end

  def test_targets_full_names_and_aliases_from_code
    signature = Signature.new(FAL)

    assert_equal 'generate', signature.target('generate').subcommand
    assert_equal 'generate', signature.target(:g).subcommand
    assert_equal 'generate', signature.target.subcommand
    assert_equal %w(model loras nsfw to debug prompt),
      signature.target('generate').signature.properties.keys
    assert_nil Signature.new(LOCATION).target.subcommand
    assert_equal 'stacks', Signature.new(MINECRAFT).target('stacks').subcommand

    error = assert_raises(Signature::UnknownSubcommand) { Signature.new(MINECRAFT).target('stac') }
    assert_equal "stac isn't a subcommand", error.message
    assert_raises(Signature::UnknownSubcommand) { Signature.new(GEN).target }
    assert_raises(Signature::UnknownSubcommand) { Signature.new('type' => 'object').target(:x) }
    assert_nil Signature.new('type' => 'object').target.subcommand
  end

  def test_targets_the_fallback_or_main_rb_for_triggers
    assert_equal 'generate', Signature.new(FAL).trigger_target.subcommand
    assert_equal 'status', Signature.new(MINECRAFT).trigger_target.subcommand
    assert_nil Signature.new(LOCATION).trigger_target.subcommand

    # gen has no fallback, so a trigger runs main.rb, with the top-level options only
    signature = GEN.merge('properties' => { 'verbose' => { 'type' => 'boolean' } })
    target = Signature.new(signature).trigger_target
    assert_nil target.subcommand
    assert_equal %w(verbose), target.signature.properties.keys
    refute_predicate target.signature, :subcommands?

    assert_nil Signature.new('type' => 'object').trigger_target.subcommand
  end

  def test_binds_triggers_to_the_fallback_or_main_rb
    result = Arguments.bind_trigger(GEN.merge('properties' => {
      'verbose' => { 'type' => 'boolean', 'default' => false }
    }))

    assert_predicate result, :valid?, result.errors.inspect
    assert_nil result.subcommand
    assert_nil result.subcommand_word
    assert_equal({ 'verbose' => false }, result.values)

    assert_equal 'status', Arguments.bind_trigger(MINECRAFT).subcommand
    assert_nil Arguments.bind_trigger(LOCATION).subcommand
    # A fallback that needs arguments still fails without them, as it would in chat
    refute_predicate Arguments.bind_trigger(FAL), :valid?
    assert_predicate Arguments.bind_trigger(nil), :valid?
    assert_predicate Arguments.bind_trigger({ 'type' => 'object', 'properties' => {} },
      positionals: false), :valid?
  end

  def test_replies_with_the_usage_of_what_went_wrong
    gen = Signature.new(GEN)
    fal = Signature.new(FAL)
    minecraft = Signature.new(MINECRAFT)

    assert_equal "Usage: #{gen.usage('gen')}", gen.usage_reply('gen', bind('', GEN))
    assert_equal "“planet” isn't a subcommand. Usage: #{gen.usage('gen')}",
      gen.usage_reply('gen', bind('planet', GEN))
    assert_equal "“s” could be status or stacks. Usage: #{minecraft.usage('mc')}",
      minecraft.usage_reply('mc', bind('s', MINECRAFT))
    assert_equal 'Usage: fal models', fal.usage_reply('fal', bind('models x', FAL))
    # The fallback ran because nothing was named, so the whole command's usage helps more
    assert_equal "Usage: #{fal.usage('fal')}", fal.usage_reply('fal', bind('', FAL))
    assert_equal 'Usage: fal generate [-m|--model <model>] [-l|--loras <loras>] [-n|--nsfw] ' \
      '[--to <to>] [-d|--debug] <prompt...>', fal.usage_reply('fal', bind('g', FAL))
    assert_equal 'Usage: weather <place...>', Signature.new('properties' => {
      'place' => { 'type' => 'string', 'x-position' => 0, 'x-rest' => true }
    }, 'required' => %w(place)).usage_reply('weather', bind('', {}))
  end

  private

  def bind(text, schema)
    Arguments.bind(tokens(text), schema)
  end

  def subcommand_and_values(text, schema)
    result = bind(text, schema)
    assert_predicate result, :valid?, result.errors.inspect
    [result.subcommand, result.values]
  end
end
