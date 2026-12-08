# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::PackageMetadata::AdvisorySyncStatusResolver, feature_category: :software_composition_analysis do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let(:now) { Time.zone.parse('2026-12-06T12:00:00Z') }

  subject(:resolve_sync_status) do
    resolve(described_class, obj: nil, ctx: { current_user: current_user }, arg_style: :internal)
  end

  around do |example|
    travel_to(now) { example.run }
  end

  before do
    stub_feature_flags(pm_advisory_graphql: true)
    stub_licensed_features(dependency_scanning: true)
    stub_application_setting(package_metadata_purl_types: ::Enums::Sbom.purl_types.values_at(:npm, :maven, :deb))
  end

  def create_checkpoint(purl_type, synced_at, **attributes)
    create(:pm_checkpoint, :v2, :advisories, purl_type: purl_type, sequence: synced_at.to_i, **attributes)
  end

  def sync_of(purl_type)
    resolve_sync_status[:purl_types].find { |sync| sync[:purl_type] == purl_type }
  end

  describe 'purl_types' do
    before do
      create_checkpoint(:npm, now - 3.hours)
      create_checkpoint(:maven, now - 90.minutes)
      create_checkpoint(:pypi, now - 1.minute)
    end

    it 'lists each package type that has advisory exports, sorted by package type' do
      expected = (::Enums::Sbom.purl_types.keys - %w[unknown not_provided conda]).sort

      expect(resolve_sync_status[:purl_types].pluck(:purl_type)).to eq(expected)
    end

    it 'excludes package types without advisory exports' do
      expect(sync_of('conda')).to be_nil
    end

    it 'is ready for an enabled package type with synced data' do
      expect(sync_of('maven')).to eq(purl_type: 'maven', status: 'ready', last_synced_at: now - 90.minutes)
    end

    it 'is syncing for an enabled package type without synced data' do
      expect(sync_of('deb')).to eq(purl_type: 'deb', status: 'syncing', last_synced_at: nil)
    end

    it 'is disabled for a package type that is not enabled, and keeps its last sync' do
      expect(sync_of('pypi')).to eq(purl_type: 'pypi', status: 'disabled', last_synced_at: now - 1.minute)
    end

    it 'is disabled for a package type that is not enabled and never synced' do
      expect(sync_of('gem')).to eq(purl_type: 'gem', status: 'disabled', last_synced_at: nil)
    end

    context 'when a full sync is in progress for an enabled package type' do
      before do
        create_checkpoint(:deb, now - 1.minute, full_sync_target_sequence: now.to_i)
      end

      it { expect(sync_of('deb')).to include(status: 'syncing', last_synced_at: nil) }
    end
  end

  describe 'synced_recently' do
    context 'when the newest sync of an enabled package type is at most 2 hours old' do
      before do
        create_checkpoint(:npm, now - 3.hours)
        create_checkpoint(:maven, now - 90.minutes)
      end

      it { expect(resolve_sync_status[:synced_recently]).to be(true) }
    end

    context 'when the newest sync of the enabled package types is older than 2 hours' do
      before do
        create_checkpoint(:npm, now - 3.hours)
        create_checkpoint(:maven, now - 2.hours - 1.second)
        create_checkpoint(:pypi, now - 1.minute)
      end

      it 'ignores package types that are not enabled' do
        expect(resolve_sync_status[:synced_recently]).to be(false)
      end
    end

    context 'when the newest sync is exactly 2 hours old' do
      before do
        create_checkpoint(:npm, now - 2.hours)
      end

      it { expect(resolve_sync_status[:synced_recently]).to be(true) }
    end

    context 'when no enabled package type synced' do
      it { expect(resolve_sync_status[:synced_recently]).to be(false) }
    end

    context 'when no package type is enabled' do
      before do
        stub_application_setting(package_metadata_purl_types: [])
        create_checkpoint(:npm, now - 1.minute)
      end

      it 'is not synced recently, and every package type is disabled', :aggregate_failures do
        expect(resolve_sync_status[:synced_recently]).to be(false)
        expect(resolve_sync_status[:purl_types].pluck(:status).uniq).to eq(%w[disabled])
      end
    end
  end

  context 'when the user is not signed in' do
    let(:current_user) { nil }

    it { is_expected.to be_nil }
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(pm_advisory_graphql: false)
    end

    it { is_expected.to be_nil }
  end

  context 'when the dependency scanning license is not available' do
    before do
      stub_licensed_features(dependency_scanning: false)
    end

    it { is_expected.to be_nil }
  end
end
