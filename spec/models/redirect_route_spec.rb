# frozen_string_literal: true

require 'spec_helper'

RSpec.describe RedirectRoute, feature_category: :groups_and_projects do
  let_it_be(:group) { create(:group) }
  let_it_be_with_reload(:redirect_route) { group.redirect_routes.create!(path: 'gitlabb') }

  it_behaves_like 'cells claimable model',
    subject_type: Cells::Claimable::CLAIMS_SUBJECT_TYPE::NAMESPACE,
    subject_key: Proc,
    source_type: Cells::Claimable::CLAIMS_SOURCE_TYPE::RAILS_TABLE_REDIRECT_ROUTES,
    claiming_attributes: [:path],
    organization_key: Proc

  describe '#cells_claims_subject_key' do
    before do
      redirect_route.update!(namespace_id: group.id)
    end

    it 'returns the same value as the namespace_id' do
      expect(redirect_route.__send__(:cells_claims_subject_key))
        .to eq(redirect_route.namespace_id)
    end

    it 'returns nil when the record has no row' do
      expect(build(:redirect_route).__send__(:cells_claims_subject_key)).to be_nil
    end
  end

  describe '#cells_claims_organization_id' do
    before do
      redirect_route.update!(namespace_id: group.id)
    end

    it 'returns the namespace organization_id' do
      expect(redirect_route.send(:cells_claims_organization_id)).to eq(group.organization_id)
    end

    it 'shares one query with cells_claims_subject_key' do
      record = described_class.find(redirect_route.id)

      recorder = ActiveRecord::QueryRecorder.new do
        record.__send__(:cells_claims_subject_key)
        record.__send__(:cells_claims_organization_id)
      end

      expect(recorder.count).to eq(1)
    end

    it 'reports an error and returns nil when the record has no row' do
      expect(Gitlab::ErrorTracking).to receive(:track_and_raise_for_dev_exception)
        .with(
          an_instance_of(Cells::Claimable::MissingOrganizationError),
          model: described_class.name, record_id: nil, feature_category: :cell
        )

      expect(build(:redirect_route).__send__(:cells_claims_organization_id)).to be_nil
    end

    context 'when the cells_claims_organization_id_in_begin_update feature flag is disabled' do
      before do
        stub_feature_flags(cells_claims_organization_id_in_begin_update: false)
      end

      it 'resolves the subject without joining namespaces' do
        record = described_class.find(redirect_route.id)

        recorder = ActiveRecord::QueryRecorder.new { record.__send__(:cells_claims_subject_key) }

        expect(recorder.log.join).not_to include('JOIN namespaces')
        expect(record.__send__(:cells_claims_subject_key)).to eq(group.id)
      end
    end
  end

  describe 'relationships' do
    it { is_expected.to belong_to(:source) }
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:source) }
    it { is_expected.to validate_presence_of(:path) }
    it { is_expected.to validate_uniqueness_of(:path).case_insensitive }
  end

  describe '.for_source_type' do
    subject { described_class.for_source_type(source_type) }

    context 'when Project' do
      let(:source_type) { Project }

      it { is_expected.to be_empty }
    end

    context 'when Namespace' do
      let(:source_type) { Namespace }

      it { is_expected.to match_array(redirect_route) }
    end
  end

  describe '.by_paths' do
    subject { described_class.by_paths(paths) }

    let_it_be(:redirect2) { group.redirect_routes.create!(path: 'gitlabb/test') }

    context 'when no matches' do
      let(:paths) { ['unknown'] }

      it { is_expected.to be_empty }
    end

    context 'when some matches' do
      let(:paths) { %w[unknown gitlabb] }

      it { is_expected.to match_array([redirect_route]) }
    end

    context 'when multiple matches' do
      let(:paths) { ['unknown', 'gitlabb', 'gitlabb/test'] }

      it { is_expected.to match_array([redirect_route, redirect2]) }
    end
  end

  describe '.matching_path_and_descendants' do
    let_it_be(:redirect2) { group.redirect_routes.create!(path: 'gitlabb/test') }
    let_it_be(:redirect3) { group.redirect_routes.create!(path: 'gitlabb/test/foo') }
    let_it_be(:redirect4) { group.redirect_routes.create!(path: 'gitlabb/test/foo/bar') }
    let_it_be(:redirect5) { group.redirect_routes.create!(path: 'gitlabb/test/baz') }

    context 'when the redirect route matches with same casing' do
      it 'returns correct routes' do
        expect(described_class.matching_path_and_descendants('gitlabb/test')).to match_array([redirect2, redirect3, redirect4, redirect5])
      end
    end

    context 'when the redirect route matches with different casing' do
      it 'returns correct routes' do
        expect(described_class.matching_path_and_descendants('GitLABB/test')).to match_array([redirect2, redirect3, redirect4, redirect5])
      end
    end
  end
end
