# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Geo::LogicalReplication::ErrorCountTracker, :use_clean_rails_memory_store_caching,
  feature_category: :geo_replication do
  subject(:tracker) { described_class.new }

  describe '#recent_increase?' do
    def sample(count, subid: 16400)
      tracker.recent_increase?(database: 'main', subid: subid, count: count)
    end

    it 'returns false on the first sample' do
      expect(sample(3)).to be(false)
    end

    it 'returns true after an increase' do
      sample(3)

      expect(sample(4)).to be(true)
    end

    it 'reports new errors until the window passes', :aggregate_failures do
      start = Time.current
      sample(3)
      sample(4)

      travel_to(start + 9.minutes) { expect(sample(4)).to be(true) }
      travel_to(start + 11.minutes) { expect(sample(4)).to be(false) }
    end

    it 'keeps the baseline while the count stays steady past the cache expiry' do
      start = Time.current
      sample(3)

      travel_to(start + 23.hours) { sample(3) }
      travel_to(start + 30.hours) { expect(sample(4)).to be(true) }
    end

    it 'resets the baseline when counts drop', :aggregate_failures do
      sample(3)
      sample(5)

      expect(sample(1)).to be(false)
      expect(sample(1)).to be(false)
      expect(sample(2)).to be(true)
    end

    it 'resets the baseline when the subscription oid changes' do
      sample(3)

      expect(sample(5, subid: 16500)).to be(false)
    end

    it 'ignores nil counts', :aggregate_failures do
      expect(sample(nil)).to be(false)
      expect(Rails.cache.read("geo:logical_replication:subscription_errors:main:16400")).to be_nil
      expect(sample(3)).to be(false)
    end
  end
end
