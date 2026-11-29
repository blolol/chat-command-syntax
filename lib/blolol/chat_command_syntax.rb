# frozen_string_literal: true

require_relative 'chat_command_syntax/version'

module Blolol
  #
  # How Wheaties reads commands typed in chat, shared by blolol-web's dispatcher, which runs them,
  # and the command runner, whose v2 commands re-parse their arguments and whose command tests go
  # through the same steps as chat:
  #
  # 1. Message finds an invocation (`.weather Seattle`) or an assignment (`Wheaties: foo is bar`).
  # 2. Resolver finds the command a name refers to. It's an interface: the dispatcher looks
  #    commands up in Postgres, and command tests in their own set of commands.
  # 3. Syntax parses the arguments into a tree, and Evaluator turns the tree into values, calling
  #    back to run the commands in brackets.
  # 4. Arguments splits options from positional arguments by the command's Signature, converts
  #    them to the types it asks for, and checks them against it.
  #
  module ChatCommandSyntax
  end
end

require_relative 'chat_command_syntax/message'
require_relative 'chat_command_syntax/syntax'
require_relative 'chat_command_syntax/evaluator'
require_relative 'chat_command_syntax/signature'
require_relative 'chat_command_syntax/arguments'
require_relative 'chat_command_syntax/resolver'
