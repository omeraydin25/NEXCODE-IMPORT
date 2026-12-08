# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::EpicsCountService, :use_clean_rails_memory_store_caching,
  feature_category: :portfolio_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :public, reporters: user) }
  let_it_be(:epic) { create(:epic, group: group) }

  subject(:service) { described_class.new(group, user) }

  describe '#relation_for_count' do
    before do
      allow(EpicsFinder).to receive(:new).and_call_original
    end

    it 'uses the EpicsFinder to scope epics' do
      expect(EpicsFinder)
        .to receive(:new)
        .with(user, group_id: group.id, state: 'opened')

      subject.count
    end
  end

  it_behaves_like 'a counter caching service with threshold'

  describe '#count' do
    before do
      stub_licensed_features(epics: true)
    end

    it 'does not execute the query with a fast timeout' do
      expect(ApplicationRecord).not_to receive(:with_fast_read_statement_timeout)

      expect(service.count).to eq(1)
    end

    context 'when fast_timeout is enabled' do
      subject(:fast_service) { described_class.new(group, user, fast_timeout: true) }

      it 'executes the query with a fast timeout' do
        expect(ApplicationRecord).to receive(:with_fast_read_statement_timeout).and_call_original

        expect(fast_service.count).to eq(1)
      end
    end
  end
end
