# frozen_string_literal: true

require 'test_helper'

# Most cases are Harby's (Wheaties v2's argument parser), from its spec, so chat keeps working the
# way it did. The ones named "unlike Harby" are what it got wrong.
class SyntaxTest < Minitest::Test
  include ChatCommandSyntaxHelpers

  def test_parses_nothing_from_blank_text
    assert_equal [], values('')
    assert_equal [], values(' ')
  end

  def test_separates_arguments_with_spaces_ignoring_extra_ones
    assert_equal ['foo', 123], values(' foo 123 ')
    assert_equal ['foo', 'bar'], values('foo   bar')
  end

  def test_only_separates_arguments_with_ascii_spaces
    assert_equal ['foo', "123　"], values("foo 123　")
    assert_equal ["foo bar"], values("foo bar")
  end

  def test_unescapes_spaces_and_slashes_in_words
    assert_equal [' foo', 123], values('\\ foo 123')
    assert_equal ['foo '], values('foo\\ ')
    assert_equal ['foo  '], values('foo\\ \\ ')
    assert_equal ['/foo/'], values('\\/foo/')
    assert_equal ['foo\\'], values('foo\\')
  end

  def test_keeps_quotes_inside_words
    assert_equal ["foo'bar", 'foo"bar', "foo'bar'", 'foo"bar"'],
      values(%q(foo'bar foo"bar foo'bar' foo"bar"))
  end

  def test_parses_single_quoted_strings_straight_or_curly
    assert_equal [12.3, 'foo bar', 'baz'], values("12.3 'foo bar' baz")
    assert_equal [12.3, 'foo bar', 'baz'], values('12.3 ‘foo bar’ baz')
    assert_equal [12.3, 'foo bar', 'baz'], values("12.3 ‘foo bar' baz")
    assert_equal ["foo'bar'", 'baz'], values("'foo\\'bar\\'' baz")
    assert_equal ['foo ‘bar’ baz'], values("'foo \\‘bar\\’ baz'")
  end

  def test_does_not_run_commands_in_single_quotes
    assert_equal ['foo', 'bar [baz qux]'], values("foo 'bar [baz qux]'")
    assert_equal ['foo (bar baz)'], values("'foo (bar baz)'")
  end

  def test_parses_double_quoted_strings_straight_or_curly
    assert_equal ['foo', 'bar', 'baz'], values('foo “bar” baz')
    assert_equal ['foo', 'bar', 'baz'], values('foo “bar" baz')
    assert_equal ['/foo/'], values('"/foo/"')
    assert_equal ['foo "bar" baz'], values('"foo \\"bar\\" baz"')
    assert_equal ['foo “bar” baz'], values('"foo \\“bar\\” baz"')
    assert_equal ['foo (bar baz)'], values('"foo (bar baz)"')
  end

  def test_runs_commands_in_double_quotes_including_quoted_ones
    assert_equal ['foo', 'foo bar(baz qux_oof blorp_blup())', 123],
      values(%q(foo "foo [bar baz 'qux oof' "blorp [blup]"]" 123), &printer)
    assert_equal ['foo_bar(baz) oo'], values('"["foo bar" baz] oo"', &printer)
    assert_equal ['foo_bar()(baz)'], values('"[["foo bar"] baz]"', &printer)
  end

  def test_splices_lists_and_hashes_into_double_quoted_strings
    assert_equal ['a b c {"d":1}'],
      values('"[list] [hash]"') { |name, _| name == 'list' ? ['a', ['b', 'c']] : { 'd' => 1 } }
  end

  def test_parses_numbers
    assert_equal [5, '5', 5.0, '5.0'], values("5 '5' 5.0 '5.0'")
    assert_equal [123, -123, 123, 0], values('123 -123 +123 0')
    assert_equal [12.3, 12.3, -12.3, 0.0], values('12.3 +12.3 -12.3 0.0')
    assert_equal ['5 0', 5, 5.0, '5 . 0'], values('5\\ 0 5 5.0 5\\ .\\ 0')
  end

  def test_keeps_what_only_looks_like_a_number_as_a_word
    assert_equal ['--123', '++123', '123abc'], values('--123 ++123 123abc')
    assert_equal ['--12.3', '++12.3', '12.3abc'], values('--12.3 ++12.3 12.3abc')
  end

  def test_keeps_a_number_as_typed
    assert_equal '007', Syntax.parse('007').first.text
  end

  def test_parses_regexps_with_their_flags
    nodes = Syntax.parse('/foo/ /foo/i /foo/xi /f\\wo/ /f[oO]{1,2}/')

    assert_equal ['/foo/', '/foo/i', '/foo/xi', '/f\\wo/', '/f[oO]{1,2}/'], nodes.map(&:text)
    assert_equal ['foo', 'foo', 'foo', 'f\\wo', 'f[oO]{1,2}'], nodes.map(&:source)
    assert_equal ['', 'i', 'ix', '', ''], nodes.map(&:flags)
    assert_equal Regexp::IGNORECASE | Regexp::EXTENDED, nodes[2].options
    assert_equal 0, nodes[0].options
  end

  def test_parses_lists
    assert_equal [%w(foo bar baz)], values('(foo bar baz)')
  end

  def test_parses_commands_in_brackets_with_their_arguments
    assert_equal ['foo', { name: 'bar', args: [5] }], values('foo [bar 5]', &recorder)
    assert_equal [{ name: 'foo', args: ['bar', 123, 'baz oof'] }],
      values("[foo bar 123 'baz oof']", &recorder)
    assert_equal [{ name: 'foo bar', args: ['baz'] }], values('[foo\\ bar baz]', &recorder)
    assert_equal [{ name: 'foo', args: ['/bar/'] }], values('[foo /bar/]', &recorder)
  end

  def test_runs_nested_commands_innermost_first
    calls = []
    values('[foo bar [baz qux]]') { |name, args| calls << name && "#{name}(#{args.join(' ')})" }
    assert_equal %w(baz foo), calls

    assert_equal ['foo', ['bar', { name: 'baz', args: [['qux']] }]],
      values('foo (bar [baz (qux)])', &recorder)
  end

  def test_runs_a_command_whose_name_is_a_command
    assert_equal [{ name: 'baz', args: ['qux'] }],
      values('[[foo bar] qux]') { |name, args| name == 'foo' ? 'baz' : { name:, args: } }
  end

  def test_rejects_a_command_name_that_is_not_text
    assert_raises(Evaluator::InvalidName) { values('[[foo] bar]') { |_name, _args| 5 } }
    assert_raises(Evaluator::InvalidName) { values('[[foo] bar]') { |_name, _args| ' ' } }
  end

  def test_unlike_harby_keeps_a_closing_bracket_outside_a_list_or_command_as_part_of_a_word
    assert_equal ['hi', ':)'], values('hi :)')
    assert_equal ['hi', ':]'], values('hi :]')
    assert_equal [{ name: 'say', args: ['hi', ':)'] }], values('[say hi :)]', &recorder)
  end

  def test_unlike_harby_keeps_text_that_only_starts_like_a_regexp_as_a_word
    assert_equal ['/usr/bin'], values('/usr/bin')
    assert_equal ['/foo/a', 'bar', 123], values('/foo/a bar 123')
    assert_equal ['//'], values('//')
  end

  def test_unlike_harby_only_parses_numbers_with_at_most_one_point
    assert_equal ['.', '1.2.3', 0.5], values('. 1.2.3 .5')
  end

  def test_unlike_harby_keeps_unclosed_quotes_and_brackets_as_words
    assert_equal ['"unclosed', 'quote'], values('"unclosed quote')
    assert_equal ['[unclosed', 'bracket'], values('[unclosed bracket')
    assert_equal ['[]', '()'], values('[] ()')
    assert_equal ['foo [bar]'], values('foo\\ [bar]')
  end

  def test_calls_lists_every_command_in_brackets_innermost_first
    nodes = Syntax.parse('a [b [c]] "x [d]" (e [f])')

    assert_equal %w(c b d f), Syntax.calls(nodes).map { Syntax.literal_name(it) }
  end

  def test_literal_name_names_a_command_only_when_its_name_needs_nothing_to_run
    names = Syntax.parse('[foo] [420] ["foo bar"] [[foo]] ["[foo]"]')
      .map { Syntax.literal_name(it) }

    assert_equal ['foo', '420', 'foo bar', nil, nil], names
  end

  def test_tokens_say_how_each_argument_was_typed
    word, number, quoted = Evaluator.new.evaluate(Syntax.parse('--x 007 "y"'))

    assert_equal ['--x', '--x', true], [word.value, word.text, word.word?]
    assert_equal [7, '007', false], [number.value, number.text, number.word?]
    assert_equal ['y', nil, false], [quoted.value, quoted.text, quoted.word?]
  end

  private

  # The arguments' values, with commands run by the block, or by a stand-in that fails
  def values(text, &call)
    call ||= ->(name, _args) { flunk "Unexpected command #{name}" }
    evaluate(Syntax.parse(text), call)
  end

  # As the dispatcher does, each command evaluates its own arguments before it runs
  def evaluate(nodes, call)
    Evaluator.new { |name, args| call.call(name, evaluate(args, call)) }
      .evaluate(nodes).map(&:value)
  end

  def recorder
    ->(name, args) { { name:, args: } }
  end

  # Harby's spec's CommandPrinterDelegate
  def printer
    normalize = ->(object) { object.to_s.gsub(/\s/, '_') }
    ->(name, args) { "#{normalize.(name)}(#{args.map(&normalize).join(' ')})" }
  end
end
