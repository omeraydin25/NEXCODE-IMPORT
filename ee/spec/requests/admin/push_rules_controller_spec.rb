# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::PushRulesController, :with_current_organization, feature_category: :source_code_management do
  include StubENV

  let_it_be(:admin) { create(:admin, organizations: [current_organization]) }

  before do
    sign_in(admin)
  end

  describe 'PATCH /admin/push_rule', :enable_admin_mode do
    let(:params) do
      {
        deny_delete_tag: "true", commit_message_regex: "any", branch_name_regex: "any",
        author_email_regex: "any", member_check: "true", file_name_regex: "any",
        max_file_size: "0", prevent_secrets: "true", commit_committer_check: "true", reject_unsigned_commits: "true",
        reject_non_dco_commits: "true", commit_committer_name_check: "true"
      }
    end

    before do
      stub_env('IN_MEMORY_APPLICATION_SETTINGS', 'false')
      stub_licensed_features(
        commit_committer_check: true,
        reject_unsigned_commits: true,
        reject_non_dco_commits: true,
        commit_committer_name_check: true)
    end

    shared_examples 'successful push rule update' do |count_change: 0|
      it 'updates organization push rule' do
        expect { patch admin_push_rule_path, params: { organization_push_rule: params } }.to change {
          OrganizationPushRule.count
        }.by(count_change)

        expect(response).to redirect_to(admin_push_rule_path)
      end

      it 'does not update push rule' do
        expect { patch admin_push_rule_path, params: { organization_push_rule: params } }
          .not_to change { PushRule.count }

        expect(response).to redirect_to(admin_push_rule_path)
      end
    end

    context 'when a sample rule does not exist' do
      it_behaves_like 'successful push rule update', count_change: 1

      it 'assigns correct organization' do
        expect(::PushRules::CreateOrUpdateService)
          .to receive(:new).with(hash_including(container: current_organization)).and_call_original

        patch admin_push_rule_path, params: { organization_push_rule: params }

        expect(OrganizationPushRuleFinder.new(current_organization).execute.organization).to eq(current_organization)
      end
    end

    context 'when a sample rule exists' do
      let_it_be(:organization_push_rule) do
        OrganizationPushRule.find_or_create_by!(organization: current_organization)
      end

      it_behaves_like 'successful push rule update', count_change: 0
    end

    context 'when push rules are unlicensed' do
      before do
        stub_licensed_features(push_rules: false)
      end

      it 'returns 404' do
        patch admin_push_rule_path, params: { organization_push_rule: params }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  describe 'GET /admin/push_rule', :enable_admin_mode do
    it 'returns 200' do
      get admin_push_rule_path

      expect(response).to have_gitlab_http_status(:ok)
    end

    context 'for push rule initialization' do
      it 'renders an empty organization push rule form' do
        expect { get admin_push_rule_path }.not_to change { OrganizationPushRule.count }

        expect(response.body).to have_css("input[name='organization_push_rule[commit_message_regex]']:not([value])")
      end

      context 'when an organization push rule exists' do
        before do
          create(:organization_push_rule, organization: current_organization, commit_message_regex: 'Fixes \d+')
        end

        it 'renders the form with the organization push rule values' do
          get admin_push_rule_path

          expect(response.body).to have_field('organization_push_rule[commit_message_regex]', with: 'Fixes \d+')
        end
      end
    end

    context 'when push rules are unlicensed' do
      before do
        stub_licensed_features(push_rules: false)
      end

      it 'returns 404' do
        get admin_push_rule_path

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end
end
