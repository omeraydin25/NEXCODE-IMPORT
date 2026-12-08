# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Import::Offline::ImportsFinder, feature_category: :importers do
  let_it_be(:user) { create(:user) }
  let_it_be(:started_import) { create(:bulk_import, :offline, :started, user: user) }
  let_it_be(:finished_import) { create(:bulk_import, :offline, :finished, user: user) }
  let_it_be(:direct_transfer_import) { create(:bulk_import, :started, user: user) }
  let_it_be(:other_user_import) { create(:bulk_import, :offline) }

  let(:params) { {} }

  subject(:finder) { described_class.new(user: user, params: params) }

  describe '#execute' do
    it 'returns only the offline imports of the user' do
      expect(finder.execute).to contain_exactly(started_import, finished_import)
    end

    context 'when sort is asc' do
      let(:params) { { sort: 'asc' } }

      it 'returns imports in ascending order' do
        expect(finder.execute.to_a).to eq([started_import, finished_import])
      end
    end

    context 'when sort is desc' do
      let(:params) { { sort: 'desc' } }

      it 'returns imports in descending order' do
        expect(finder.execute.to_a).to eq([finished_import, started_import])
      end
    end

    context 'when status is specified' do
      let(:params) { { status: 'started' } }

      it 'returns only imports with that status' do
        expect(finder.execute).to contain_exactly(started_import)
      end
    end

    context 'when status is invalid' do
      let(:params) { { status: 'i_am_invalid' } }

      it 'does not filter by status' do
        expect(finder.execute).to contain_exactly(started_import, finished_import)
      end
    end
  end
end
