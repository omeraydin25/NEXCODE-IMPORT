# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::DataBuilder::Issuable, feature_category: :quality_management do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user) }

  describe '#build' do
    subject(:data) { described_class.new(work_item).build(user: user, action: 'updated') }

    context 'when issuable is a work item of type test case' do
      let(:work_item) { create(:work_item, :test_case, project: project) }

      it 'uses issue as the object kind to keep legacy test case payloads unchanged', :aggregate_failures do
        expect(data[:object_kind]).to eq('issue')
        expect(data[:event_type]).to eq('issue')
        expect(data.dig(:object_attributes, :id)).to eq(work_item.id)
        expect(data.dig(:object_attributes, :type)).to eq('Test Case')
      end

      context 'when the test case is confidential' do
        let(:work_item) { create(:work_item, :test_case, :confidential, project: project) }

        it 'uses confidential_issue as the event type' do
          expect(data[:event_type]).to eq('confidential_issue')
        end
      end
    end

    context 'when issuable is a work item of type requirement' do
      let(:work_item) { create(:work_item, :requirement, project: project) }

      it 'keeps work_item as the object kind' do
        expect(data[:object_kind]).to eq('work_item')
      end
    end
  end
end
