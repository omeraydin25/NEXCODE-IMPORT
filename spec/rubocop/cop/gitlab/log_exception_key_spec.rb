# frozen_string_literal: true

require 'rubocop_spec_helper'
require_relative '../../../../rubocop/cop/gitlab/log_exception_key'

RSpec.describe RuboCop::Cop::Gitlab::LogExceptionKey, feature_category: :tooling do
  describe 'scalar exception values in log calls' do
    it 'flags an exception class name' do
      expect_offense(<<~RUBY)
        Gitlab::AppLogger.error(message: 'Failed', exception: e.class.name)
                                                   ^^^^^^^^^^^^^^^^^^^^^^^ [...]
      RUBY
    end

    it 'flags an exception message' do
      expect_offense(<<~RUBY)
        logger.warn(message: 'Failed', exception: e.message)
                                       ^^^^^^^^^^^^^^^^^^^^ [...]
      RUBY
    end

    it 'flags a string key in a braced hash' do
      expect_offense(<<~RUBY)
        logger.error({ 'exception' => error.class.name, status_code: 500 })
                       ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ [...]
      RUBY
    end

    it 'flags a string literal' do
      expect_offense(<<~RUBY)
        log_error('Failed', exception: "\#{e.class}: \#{e.message}")
                            ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ [...]
      RUBY
    end

    it 'flags an exception in a local variable' do
      expect_offense(<<~RUBY)
        exception = StandardError.new
        logger.info(message: 'Failed', exception: exception)
                                       ^^^^^^^^^^^^^^^^^^^^ [...]
      RUBY
    end

    it 'flags an exception in an instance variable' do
      expect_offense(<<~RUBY)
        Gitlab::AppLogger.error(message: 'Failed', exception: @error)
                                                   ^^^^^^^^^^^^^^^^^ [...]
      RUBY
    end

    it 'flags a structured payload' do
      expect_offense(<<~RUBY)
        build_structured_payload(message: 'Failed', exception: e.to_s)
                                                    ^^^^^^^^^^^^^^^^^ [...]
      RUBY
    end
  end

  describe 'allowed usage' do
    it 'allows LabKit error fields' do
      expect_no_offenses(<<~RUBY)
        Gitlab::AppLogger.error(message: 'Failed', Labkit::Fields::ERROR_TYPE => e.class.name, Labkit::Fields::ERROR_MESSAGE => e.message)
      RUBY
    end

    it 'allows an exception object in a log helper' do
      expect_no_offenses(<<~RUBY)
        begin
          work
        rescue StandardError => e
          log_error('Failed', exception: e)
        end
      RUBY
    end

    it 'allows a scalar exception in a non-log call' do
      expect_no_offenses(<<~RUBY)
        ServiceResponse.error(message: 'Failed', payload: { exception: e.message })
      RUBY
    end

    it 'allows a scalar exception in a hash outside a method call' do
      expect_no_offenses(<<~RUBY)
        { exception: e.message }
      RUBY
    end

    it 'allows a scalar exception in a method that does not log' do
      expect_no_offenses(<<~RUBY)
        notify(exception: e.message)
      RUBY
    end

    it 'allows error on a receiver that is not a logger' do
      expect_no_offenses(<<~RUBY)
        ServiceResponse.error(message: 'Failed', exception: e.message)
      RUBY
    end
  end
end
