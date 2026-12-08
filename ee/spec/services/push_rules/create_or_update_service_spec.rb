# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PushRules::CreateOrUpdateService, feature_category: :source_code_management do
  let_it_be_with_reload(:container) { create(:project) }
  let_it_be(:user) { create(:user) }

  let(:params) { { max_file_size: 28 } }

  subject(:service) { described_class.new(container: container, current_user: user, params: params) }

  # Requires `current_push_rule` to return the persisted push rule for the container.
  shared_examples 'filtering push rule params' do
    context 'with allowed and unsupported fields' do
      let(:params) { { unsupported_field: 1, max_file_size: 20 } }

      it 'ignores unsupported fields and keeps allowed fields', :aggregate_failures do
        response = service.execute

        expect(response).to be_success
        expect(current_push_rule.max_file_size).to eq(20)
      end
    end

    context 'with conditional field when license allows it' do
      let(:params) { { max_file_size: 20, reject_unsigned_commits: true } }

      before do
        stub_licensed_features(reject_unsigned_commits: true)
      end

      it 'applies the conditional field', :aggregate_failures do
        response = service.execute

        expect(response).to be_success
        expect(current_push_rule).to have_attributes(max_file_size: 20, reject_unsigned_commits: true)
      end
    end

    context 'with conditional field when license does not allow it' do
      let(:params) { { max_file_size: 20, reject_unsigned_commits: true } }

      before do
        stub_licensed_features(reject_unsigned_commits: false)
      end

      it 'ignores the conditional field and keeps allowed fields', :aggregate_failures do
        response = service.execute

        expect(response).to be_success
        expect(current_push_rule).to have_attributes(max_file_size: 20, reject_unsigned_commits: be_falsey)
      end
    end
  end

  context 'when container is an organization' do
    let_it_be(:container) { create(:organization) }

    context 'with existing global push rule' do
      let_it_be(:push_rule) { create(:organization_push_rule, organization_id: container.id) }

      it 'updates existing organization push rule' do
        expect { subject.execute }
          .to not_change { OrganizationPushRule.count }
          .and change { push_rule.reload.max_file_size }.to(28)
      end

      it 'returns OrganizationPushRule in a successful service response', :aggregate_failures do
        response = subject.execute

        expect(response).to be_success
        expect(response.payload).to match(push_rule: OrganizationPushRuleFinder.new(container).execute)
      end
    end

    context 'without existing global push rule' do
      it 'creates a new push rule', :aggregate_failures do
        expect { service.execute }.to change { OrganizationPushRule.count }.by(1)

        expect(OrganizationPushRuleFinder.new(container).execute.max_file_size).to eq(28)
      end

      it 'responds with a successful service response', :aggregate_failures do
        response = service.execute

        expect(response).to be_success
        expect(response.payload).to match(push_rule: OrganizationPushRuleFinder.new(container).execute)
      end
    end

    context 'with filtering for organization containers' do
      let_it_be(:push_rule) { create(:organization_push_rule, organization: container) }

      let(:current_push_rule) { OrganizationPushRuleFinder.new(container).execute }

      it_behaves_like 'filtering push rule params'
    end
  end

  context 'when container is a group' do
    let_it_be_with_reload(:container) { create(:group) }

    context 'with existing group push rule' do
      let_it_be(:group_push_rule) { create(:group_push_rule, group: container) }

      it 'updates existing group push rule' do
        expect { service.execute }
          .to not_change { GroupPushRule.count }
                .and change { group_push_rule.reload.max_file_size }.to(28)
      end

      it 'responds with a successful service response', :aggregate_failures do
        response = service.execute

        expect(response).to be_success
        expect(response.payload).to match(push_rule: container.group_push_rule)
      end

      it 'audits the changes' do
        expect { service.execute }.to change { AuditEventReader.count }.by(1)
      end

      context 'with a failed update' do
        let(:params) { { max_file_size: -28 } }

        it 'responds with an error service response', :aggregate_failures do
          response = service.execute

          expect(response).to be_error
          expect(response.message).to eq('Max file size must be greater than or equal to 0')
          expect(response.payload).to match(push_rule: group_push_rule)
        end

        it 'does not audit the changes' do
          expect { service.execute }.not_to change { AuditEventReader.count }
        end
      end

      it_behaves_like 'filtering push rule params' do
        let(:current_push_rule) { group_push_rule.reload }
      end
    end

    context 'without existing group push rule' do
      let(:current_push_rule) { GroupPushRule.find_by(group: container) }

      it 'creates a new group push rule', :aggregate_failures do
        expect { service.execute }.to change { GroupPushRule.count }.by(1)

        expect(container.group_push_rule.max_file_size).to eq(28)
      end

      it 'responds with a successful service response', :aggregate_failures do
        response = service.execute

        expect(response).to be_success
        expect(response.payload).to match(push_rule: container.group_push_rule)
      end

      it 'audits the changes' do
        expect { service.execute }.to change { AuditEventReader.count }.by(1)
      end

      context 'with a failed update' do
        let(:params) { { max_file_size: -28 } }

        it 'responds with an error service response', :aggregate_failures do
          response = service.execute

          expect(response).to be_error
          expect(response.message).to eq('Max file size must be greater than or equal to 0')
          expect(response.payload).to match(push_rule: container.group_push_rule)
        end
      end

      it_behaves_like 'filtering push rule params'
    end
  end

  context 'with existing push rule' do
    let_it_be(:push_rule) { create(:push_rule, project: container) }

    it 'updates existing push rule' do
      expect { service.execute }
        .to not_change { PushRule.count }
        .and change { push_rule.reload.max_file_size }.to(28)
    end

    it 'responds with a successful service response', :aggregate_failures do
      response = service.execute

      expect(response).to be_success
      expect(response.payload).to match(push_rule: push_rule)
    end

    context 'with a failed update' do
      let(:params) { { max_file_size: -28 } }

      it 'responds with an error service response', :aggregate_failures do
        response = service.execute

        expect(response).to be_error
        expect(response.message).to eq('Max file size must be greater than or equal to 0')
        expect(response.payload).to match(push_rule: push_rule)
      end
    end
  end

  context 'without existing push rule' do
    it 'creates a new push rule', :aggregate_failures do
      expect { service.execute }.to change { PushRule.count }.by(1)

      expect(container.push_rule.max_file_size).to eq(28)
    end

    it 'responds with a successful service response', :aggregate_failures do
      response = service.execute

      expect(response).to be_success
      expect(response.payload).to match(push_rule: container.push_rule)
    end

    context 'with a failed update' do
      let(:params) { { max_file_size: -28 } }

      it 'responds with an error service response', :aggregate_failures do
        response = service.execute

        expect(response).to be_error
        expect(response.message).to eq('Max file size must be greater than or equal to 0')
        expect(response.payload).to match(push_rule: container.push_rule)
      end
    end
  end
end
