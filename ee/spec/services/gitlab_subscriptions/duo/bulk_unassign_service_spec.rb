# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::Duo::BulkUnassignService, feature_category: :seat_cost_management do
  let_it_be(:users) { create_list(:user, 5) }
  let_it_be(:add_on) { create(:gitlab_subscription_add_on) }
  let_it_be(:add_on_purchase) do
    create(:gitlab_subscription_add_on_purchase, quantity: 10, add_on: add_on)
  end

  shared_examples 'assignments error' do |error_type|
    let(:expected_logs) do
      {
        add_on_purchase_id: add_on_purchase.id,
        message: 'Duo Bulk User Unassignment',
        response_type: 'error',
        payload: { errors: error_type }
      }
    end

    it 'returns an error without recording a removal' do
      expect(Gitlab::AppLogger).to receive(:error).with(expected_logs)

      expect { response }.not_to change { add_on_purchase.assigned_users.count }

      expect(response.error?).to be_truthy
      expect(response.errors).to eq([error_type])
      expect(destroy_versions).to be_empty
    end

    it 'executes a limited number of queries', :use_clean_rails_redis_caching do
      control = ActiveRecord::QueryRecorder.new { response }

      expect(control.count).to be <= 3
    end
  end

  shared_examples 'successful user unassignment' do
    let(:expected_logs) do
      {
        add_on_purchase_id: add_on_purchase.id,
        message: 'Duo Bulk User Unassignment',
        response_type: 'success',
        payload: { users: expected_users.map(&:id) }
      }
    end

    before do
      users.each do |user|
        create(:gitlab_subscription_user_add_on_assignment, add_on_purchase: add_on_purchase, user: user)
      end
    end

    it 'unassigns users successfully' do
      expect(Gitlab::AppLogger).to receive(:info).with(expected_logs)

      expect { response }.to change { add_on_purchase.assigned_users.count }.by(-users.count)

      expect(response.success?).to be_truthy
      expect(response[:users]).to match_array(expected_users)
    end

    it 'deletes the batch in one query without reloading the removed seats', :use_clean_rails_redis_caching do
      control = ActiveRecord::QueryRecorder.new { response }

      expect(control.log.grep(/DELETE FROM .*subscription_user_add_on_assignments/).size).to eq(1)
      expect(control.log.grep(/\ASELECT .* FROM "subscription_user_add_on_assignments"/)).to be_empty
      expect(control.count).to be <= 3 + users.size
    end
  end

  describe '#execute' do
    subject(:response) do
      described_class.new(add_on_purchase: add_on_purchase, user_ids: user_ids).execute
    end

    let(:destroy_versions) do
      GitlabSubscriptions::UserAddOnAssignmentVersion.where(purchase_id: add_on_purchase.id, event: 'destroy')
    end

    context 'when user IDs are invalid' do
      let(:user_ids) { [-non_existing_record_id, non_existing_record_id] }

      include_examples 'assignments error', 'NO_ASSIGNMENTS_FOUND'
    end

    context 'when users are not already assigned' do
      let(:user_ids) { users.map(&:id) }

      include_examples 'assignments error', 'NO_ASSIGNMENTS_FOUND'
    end

    context 'when only one of the requested users has a seat' do
      let(:user_ids) { users.map(&:id) }

      it 'records only the removed assignment with no manual actor', :aggregate_failures do
        assignment = create(:gitlab_subscription_user_add_on_assignment, add_on_purchase: add_on_purchase,
          user: users.first)

        expect { response }.to change { add_on_purchase.assigned_users.count }.from(1).to(0)
        expect(response).to be_success
        expect(destroy_versions.pluck(:item_id, :user_id, :whodunnit))
          .to contain_exactly([assignment.id, users.first.id, nil])
      end
    end

    context 'when users are already assigned' do
      let(:user_ids) { users.map(&:id) }
      let(:expected_users) { users }

      include_examples 'successful user unassignment'

      it 'removes the seats without writing history when versioning is disabled for the request' do
        PaperTrail.request(enabled: false) { expect(response).to be_success }

        expect(add_on_purchase.assigned_users).to be_empty
        expect(destroy_versions).to be_empty
      end

      it 'propagates the database error and rolls back all removals if a later version is rejected' do
        # The second actor exceeds the database's 255-character limit for whodunnit.
        allow(PaperTrail.request).to receive(:whodunnit).and_return(users.first.id.to_s, 'x' * 256)

        expect { response }.to raise_error(ActiveRecord::StatementInvalid) do |error|
          expect(error.cause).to be_a(PG::CheckViolation)
        end
        expect(add_on_purchase.assigned_users.pluck(:user_id)).to match_array(user_ids)
        expect(destroy_versions).to be_empty
      end
    end
  end
end
