# frozen_string_literal: true

require 'minitest/autorun'
require 'blolol/chat_command_syntax'

module ChatCommandSyntaxHelpers
  include Blolol::ChatCommandSyntax

  # Evaluated arguments, as the dispatcher passes them to Arguments.bind, without running commands
  def tokens(text)
    Evaluator.new { flunk 'Unexpected command' }.evaluate(Syntax.parse(text))
  end
end
