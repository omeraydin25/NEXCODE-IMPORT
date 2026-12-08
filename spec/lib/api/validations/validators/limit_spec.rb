# frozen_string_literal: true

require 'fast_spec_helper'
require_relative '../../../../support/helpers/api_validators_helpers'
require 'grape'

RSpec.describe API::Validations::Validators::Limit do
  include ApiValidatorsHelpers

  subject do
    described_class.new(['test'], 255, false, scope.new, {})
  end

  context 'valid limit param' do
    it 'does not raise a validation error' do
      expect_no_validation_error('test' => '123-456')
      expect_no_validation_error('test' => '00000000-ffff-0000-ffff-000000000000')
      expect_no_validation_error('test' => 'a' * 255)
    end
  end

  context 'longer than limit param' do
    it 'raises a validation error' do
      expect_validation_error('test' => 'a' * 256)
    end
  end

  context 'value is nil' do
    it 'does not raise a validation error' do
      expect_no_validation_error('test' => nil)
    end
  end

  context 'when value does not respond to size' do
    it 'does not raise a validation error' do
      expect_no_validation_error('test' => true)
      expect_no_validation_error('test' => false)
      expect_no_validation_error('test' => 1.5)
    end
  end

  context 'when value is an array' do
    subject do
      described_class.new(['test'], 2, false, scope.new, {})
    end

    it 'does not raise a validation error when within limit' do
      expect_no_validation_error('test' => %w[a b])
    end

    it 'raises a validation error when exceeding limit' do
      expect_validation_error('test' => %w[a b c])
    end
  end
end
