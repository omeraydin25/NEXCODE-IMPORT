# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::Decisions::BaseService, feature_category: :team_planning do
  let_it_be(:project) { create(:project) }
  let_it_be(:reporter) { create(:user, reporter_of: project) }
  let_it_be(:guest) { create(:user, guest_of: project) }
  let_it_be_with_refind(:work_item) { create(:work_item, project: project) }

  let(:decision) { create(:work_item_decision, work_item: work_item) }
  let(:current_user) { reporter }
  let(:params) { { some_key: 'value' } }

  subject(:service) { described_class.new(current_user: current_user, decision: decision, params: params) }

  describe '#initialize' do
    it 'sets instance variables when initialized with decision' do
      expect(service.send(:decision)).to eq(decision)
      expect(service.send(:work_item)).to eq(work_item)
      expect(service.send(:current_user)).to eq(current_user)
      expect(service.send(:params)).to eq(params)
    end

    it 'sets work_item directly when provided' do
      service = described_class.new(current_user: current_user, work_item: work_item)

      expect(service.send(:decision)).to be_nil
      expect(service.send(:work_item)).to eq(work_item)
      expect(service.send(:current_user)).to eq(current_user)
      expect(service.send(:params)).to eq({})
    end

    context 'when both work_item and decision are provided' do
      let_it_be(:other_work_item) { create(:work_item) }

      it 'uses the work item of the decision' do
        service = described_class.new(current_user: current_user, work_item: other_work_item, decision: decision)

        expect(service.send(:work_item)).to eq(work_item)
      end
    end
  end

  describe '#allowed?' do
    let(:subclass) do
      Class.new(described_class) do
        private

        def required_ability
          :update_work_item_decision
        end
      end
    end

    subject(:subclass_service) { subclass.new(current_user: current_user, decision: decision, params: params) }

    before do
      stub_licensed_features(ai_workflows: true)
    end

    it 'returns true when user has required ability and decision_log widget is present' do
      expect(subclass_service.send(:allowed?)).to be(true)
    end

    it 'returns false when user does not have required ability' do
      service = subclass.new(current_user: guest, decision: decision)

      expect(service.send(:allowed?)).to be(false)
    end

    it 'returns false when decision_log widget is not available' do
      stub_licensed_features(ai_workflows: false)

      expect(subclass_service.send(:allowed?)).to be(false)
    end
  end

  describe '#required_ability' do
    it 'raises Gitlab::AbstractMethodError' do
      expect { service.send(:required_ability) }.to raise_error(
        Gitlab::AbstractMethodError,
        "#{described_class} must implement #required_ability"
      )
    end
  end

  describe '#with_locked_decision' do
    it 'locks the decision', :lock_recorder do
      expect { service.send(:with_locked_decision) { nil } }.to lock_rows(decision => 'FOR UPDATE')
    end

    it 'opens a transaction while running the block' do
      depth_before = ApplicationRecord.connection.open_transactions
      depth_inside = nil

      service.send(:with_locked_decision) do
        depth_inside = ApplicationRecord.connection.open_transactions
      end

      expect(depth_inside).to be > depth_before
    end

    it 'returns the value of the block' do
      expect(service.send(:with_locked_decision) { :result }).to eq(:result)
    end

    it 'rolls back writes made in the block when it raises' do
      original = decision.description

      expect do
        service.send(:with_locked_decision) do
          decision.update!(description: 'changed')
          raise ActiveRecord::RecordInvalid, decision
        end
      end.to raise_error(ActiveRecord::RecordInvalid)

      expect(decision.reload.description).to eq(original)
    end

    it 'reattaches the work_item association target after lock! reloads' do
      service.send(:with_locked_decision) do
        expect(decision.association(:work_item).target).to eq(work_item)
      end
    end
  end
end
