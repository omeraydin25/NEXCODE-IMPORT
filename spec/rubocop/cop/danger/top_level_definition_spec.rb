# frozen_string_literal: true

require 'rubocop_spec_helper'
require_relative '../../../../rubocop/cop/danger/top_level_definition'

RSpec.describe RuboCop::Cop::Danger::TopLevelDefinition, :config, feature_category: :tooling do
  let(:msg) do
    'Methods and constants defined outside a class or module in a Dangerfile are shared ' \
      'by all Dangerfiles and can collide. Move them to a Danger plugin in tooling/danger/, ' \
      'or wrap them in a class or module. See https://gitlab.com/gitlab-org/gitlab/-/issues/454412'
  end

  it 'registers an offense for a top-level method definition' do
    expect_offense(<<~RUBY, msg: msg)
      def helper_message
      ^^^^^^^^^^^^^^^^^^ %{msg}
        'message'
      end
    RUBY
  end

  it 'registers an offense for a top-level singleton method definition' do
    expect_offense(<<~RUBY, msg: msg)
      def self.helper_message
      ^^^^^^^^^^^^^^^^^^^^^^^ %{msg}
        'message'
      end
    RUBY
  end

  it 'registers an offense for a top-level constant' do
    expect_offense(<<~RUBY, msg: msg)
      SEE_DOC = 'See the documentation.'
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ %{msg}
    RUBY
  end

  it 'registers an offense for definitions inside a block' do
    expect_offense(<<~RUBY, msg: msg)
      if helper.ci?
        LABEL = 'label'
        ^^^^^^^^^^^^^^^ %{msg}
      end

      changes.each do |change|
        def helper_message
        ^^^^^^^^^^^^^^^^^^ %{msg}
        end
      end
    RUBY
  end

  it 'does not register an offense for definitions inside a class or module' do
    expect_no_offenses(<<~RUBY)
      module Tooling
        class MyDangerfile
          SEE_DOC = 'See the documentation.'

          def helper_message
            SEE_DOC
          end

          class << self
            def build
            end
          end
        end
      end
    RUBY
  end
end
