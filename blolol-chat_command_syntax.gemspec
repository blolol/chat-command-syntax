# frozen_string_literal: true

require_relative 'lib/blolol/chat_command_syntax/version'

Gem::Specification.new do |spec|
  spec.name = 'blolol-chat_command_syntax'
  spec.version = Blolol::ChatCommandSyntax::VERSION
  spec.authors = ['Ross Paffett']
  spec.email = ['ross@rosspaffett.com']

  spec.summary = "Parses Wheaties commands typed in chat, and binds their arguments to commands' " \
    'signatures'
  spec.homepage = 'https://github.com/blolol/chat-command-syntax'
  spec.required_ruby_version = '>= 3.4'

  spec.files = Dir['lib/**/*.rb', 'README.md']
  spec.require_paths = %w(lib)

  spec.add_dependency 'json_schemer', '~> 2.5'
end
