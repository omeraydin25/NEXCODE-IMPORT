# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::Errors::ContainerRepositorySyncError, :geo, feature_category: :geo_replication do
  def failure(tag, error_class = 'StandardError')
    { tag: tag, error_class: error_class }
  end

  describe '#message' do
    it 'reports the failure count, the number attempted and the tag name' do
      error = described_class.new([failure('latest')], 1)

      expect(error.message).to eq('1 of 1 tag failed to sync: latest')
    end

    it 'pluralizes on the number attempted rather than the number failed' do
      error = described_class.new([failure('latest')], 3)

      expect(error.message).to eq('1 of 3 tags failed to sync: latest')
    end

    it 'caps the reported tag list and counts the remainder' do
      failures = (1..12).map { |i| failure("v#{i}") }

      error = described_class.new(failures, 12)

      expect(error.message).to eq('12 of 12 tags failed to sync: v1, v2, v3, v4, v5, and 7 more')
    end

    it 'truncates an individual tag name' do
      error = described_class.new([failure('a' * 40)], 1)

      expect(error.message).to eq("1 of 1 tag failed to sync: #{'a' * 21}...")
    end
  end

  describe '#to_s' do
    it 'matches #message, which is what the Geo logger reports' do
      error = described_class.new([failure('latest')], 1)

      expect(error.to_s).to eq(error.message)
    end
  end

  describe '#sentry_extra_data' do
    it 'reports the counts and a tally of the per-tag error classes' do
      failures = [
        failure('latest', 'Net::OpenTimeout'),
        failure('v1.0', 'Net::OpenTimeout'),
        failure('v2.0', 'StandardError')
      ]

      error = described_class.new(failures, 4)

      expect(error.sentry_extra_data).to eq(
        failed_tag_count: 3,
        attempted: 4,
        failed_error_classes: { 'Net::OpenTimeout' => 2, 'StandardError' => 1 }
      )
    end
  end
end
