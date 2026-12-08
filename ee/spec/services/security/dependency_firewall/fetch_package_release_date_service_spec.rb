# frozen_string_literal: true

require 'fast_spec_helper'
require_relative '../../../../app/services/security/dependency_firewall/fetch_package_release_date_service'

RSpec.describe Security::DependencyFirewall::FetchPackageReleaseDateService, feature_category: :dependency_firewall do
  using RSpec::Parameterized::TableSyntax

  describe '#execute' do
    subject(:result) { described_class.new(name: 'lodash', purl_type: 'npm', version: '4.17.21').execute }

    it 'returns an unknown release date, which counts as too new', :aggregate_failures do
      expect(result).to eq(described_class::Result.new(status: :unknown, published_at: nil))
      expect(result.too_new?(3.days)).to be(true)
    end
  end

  describe 'Result' do
    def result_for(status, age)
      described_class::Result.new(status: status, published_at: age&.ago)
    end

    describe '#known?' do
      where(:status, :age, :known) do
        :found        | 1.day | true
        :found        | nil   | false
        :unknown      | 1.day | false
        :unknown      | nil   | false
        :sync_pending | 1.day | false
      end

      with_them do
        it { expect(result_for(status, age).known?).to be(known) }
      end
    end

    describe '#too_new?', :freeze_time do
      where(:status, :age, :min_age, :too_new) do
        :found        | 1.day               | 3.days   | true
        :found        | (3.days - 1.second) | 3.days   | true
        :found        | 3.days              | 3.days   | false
        :found        | 4.days              | 3.days   | false
        :found        | 1.day               | 12.hours | false
        :found        | nil                 | 3.days   | true
        :unknown      | 4.days              | 3.days   | true
        :unknown      | nil                 | 3.days   | true
        :sync_pending | 4.days              | 3.days   | true
      end

      with_them do
        it { expect(result_for(status, age).too_new?(min_age)).to be(too_new) }
      end
    end
  end
end
