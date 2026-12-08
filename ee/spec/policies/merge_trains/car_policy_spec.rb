# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeTrains::CarPolicy, feature_category: :merge_trains do
  let_it_be(:project) { create(:project) }
  let_it_be(:car) { create(:merge_train_car, target_project: project) }
  let_it_be(:user) { create(:user, developer_of: project) }

  subject(:policy) { described_class.new(user, car) }

  it { is_expected.to delegate_to(ProjectPolicy) }

  describe 'read_merge_train_car' do
    it { expect_allowed(:read_merge_train_car) }

    context 'when the user is not a project member' do
      let(:user) { create(:user) }

      it { expect_disallowed(:read_merge_train_car) }
    end
  end

  describe 'delete_merge_train_car' do
    it { expect_allowed(:delete_merge_train_car) }

    context 'when the user cannot cancel_pipeline' do
      before do
        stub_permissions(cancel_pipeline: false)
      end

      it { expect_disallowed(:delete_merge_train_car) }
    end

    context 'when the user cannot update_merge_request' do
      before do
        stub_permissions(update_merge_request: false)
      end

      it { expect_disallowed(:delete_merge_train_car) }
    end
  end
end
