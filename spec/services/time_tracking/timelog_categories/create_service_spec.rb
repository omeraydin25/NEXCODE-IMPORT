# frozen_string_literal: true

require 'spec_helper'

RSpec.describe TimeTracking::TimelogCategories::CreateService, feature_category: :team_planning do
  describe '#execute' do
    let_it_be(:user) { create(:user) }

    let(:params) { attributes_for(:timelog_category, namespace: group) }

    subject(:response) { described_class.new(namespace: group, current_user: user, params: params).execute }

    context 'when user does not have permission' do
      let_it_be(:group) { create(:group) }

      before_all do
        group.add_developer(user)
      end

      it 'returns an error' do
        expect(response).to be_error
        expect(response.message).to match_array(
          ['You have insufficient permissions to create timelog categories for this namespace'])
      end

      context 'when there is no current user' do
        let(:current_user) { nil }

        subject(:response) do
          described_class.new(namespace: group, current_user: current_user, params: params).execute
        end

        it 'returns an error' do
          expect(response).to be_error
          expect(response.message).to match_array(
            ['You have insufficient permissions to create timelog categories for this namespace'])
        end
      end
    end

    context 'when user has permission' do
      let_it_be(:group) { create(:group) }

      before_all do
        group.add_maintainer(user)
      end

      it 'creates a timelog category' do
        expect(response).to be_success
        expect(response.payload[:timelog_category]).to be_a(TimeTracking::TimelogCategory)
      end

      it 'returns an error when the timelog category is not persisted' do
        params[:name] = nil

        expect(response).to be_error
        expect(response.message).to match_array(["Name can't be blank"])
      end
    end
  end
end
