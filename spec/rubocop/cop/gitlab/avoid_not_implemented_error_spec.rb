# frozen_string_literal: true

require 'rubocop_spec_helper'

require_relative '../../../../rubocop/cop/gitlab/avoid_not_implemented_error'

RSpec.describe RuboCop::Cop::Gitlab::AvoidNotImplementedError, feature_category: :tooling do
  let(:msg) do
    'Use `Gitlab::AbstractMethodError` instead of `NotImplementedError` for abstract methods. ' \
      'See https://docs.gitlab.com/development/reusing_abstractions/#abstract-methods-in-base-classes ' \
      'for more information.'
  end

  shared_examples 'flags the raise' do |raise_code|
    it "flags `#{raise_code}` as the whole body of a def" do
      expect_offense(<<~RUBY, raise_code: raise_code)
        def execute
          # Subclasses must implement this.
          %{raise_code}
          ^{raise_code} #{msg}
        end
      RUBY
    end

    it "flags `#{raise_code}` as the whole body of a def self." do
      expect_offense(<<~RUBY, raise_code: raise_code)
        def self.execute
          %{raise_code}
          ^{raise_code} #{msg}
        end
      RUBY
    end

    it "flags `#{raise_code}` as the body of an endless def" do
      expect_offense(<<~RUBY, raise_code: raise_code)
        def execute = %{raise_code}
                      ^{raise_code} #{msg}
      RUBY
    end
  end

  [
    'raise NotImplementedError',
    'raise ::NotImplementedError',
    "raise NotImplementedError, 'must be implemented'",
    'raise(NotImplementedError)',
    "raise(NotImplementedError, 'must be implemented')",
    'fail NotImplementedError',
    "fail ::NotImplementedError, 'must be implemented'",
    'raise NotImplementedError.new',
    "raise NotImplementedError.new('must be implemented')",
    "raise ::NotImplementedError.new('must be implemented')",
    'raise(NotImplementedError.new)'
  ].each do |raise_code|
    it_behaves_like 'flags the raise', raise_code
  end

  it 'does not flag a raise outside a method' do
    expect_no_offenses(<<~RUBY)
      raise NotImplementedError
    RUBY
  end

  it 'does not flag a raise that is one of several statements' do
    expect_no_offenses(<<~RUBY)
      def execute
        log_call
        raise NotImplementedError
      end
    RUBY
  end

  it 'does not flag a raise inside conditionals' do
    expect_no_offenses(<<~RUBY)
      def execute
        if enabled?
          raise NotImplementedError
        else
          raise NotImplementedError, 'disabled'
        end
      end

      def kind
        unless supported?
          raise NotImplementedError
        end
      end

      def type
        case value
        when :a then 1
        else raise NotImplementedError
        end
      end
    RUBY
  end

  it 'does not flag a raise inside a rescue' do
    expect_no_offenses(<<~RUBY)
      def execute
        run
      rescue StandardError
        raise NotImplementedError
      end
    RUBY
  end

  it 'does not flag a raise with a modifier guard' do
    expect_no_offenses(<<~RUBY)
      def execute
        raise NotImplementedError unless enabled?
      end
    RUBY
  end

  it 'does not flag a raise inside a block' do
    expect_no_offenses(<<~RUBY)
      let(:service) { raise NotImplementedError }

      def execute
        items.each { raise NotImplementedError }
      end
    RUBY
  end

  it 'does not flag a raise used as an operand' do
    expect_no_offenses(<<~RUBY)
      def execute
        foo || raise(NotImplementedError)
      end
    RUBY
  end

  it 'does not flag unrelated code' do
    expect_no_offenses(<<~RUBY)
      def a = raise(Gitlab::AbstractMethodError)
      def b = raise(ArgumentError, 'invalid')
      def c = raise(Foo::NotImplementedError)
      def d = raise(Foo::NotImplementedError.new)
      def e = rescue_from(NotImplementedError)
      def f = foo.raise(NotImplementedError)
      expect { subject }.to raise_error(NotImplementedError)
    RUBY
  end
end
