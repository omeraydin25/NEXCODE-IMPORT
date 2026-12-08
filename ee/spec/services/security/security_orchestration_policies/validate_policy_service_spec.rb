# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecurityOrchestrationPolicies::ValidatePolicyService, feature_category: :security_policy_management do
  using RSpec::Parameterized::TableSyntax

  describe '#execute' do
    let(:service) { described_class.new(container: container, params: { policy: policy, operation: operation }) }
    let(:operation) { :append }
    let(:enabled) { true }
    let(:policy_type) { 'scan_execution_policy' }
    let(:name) { 'New policy' }
    let(:rule) { { agents: { production: {} } } }
    let(:rules) { [rule] }
    let(:policy) do
      {
        type: policy_type,
        name: name,
        enabled: enabled,
        rules: rules
      }
    end

    subject(:result) { service.execute }

    shared_examples 'checks only if policy is enabled' do
      let(:enabled) { false }

      it { expect(result[:status]).to eq(:success) }
    end

    shared_examples 'sets validation errors' do |message:, field: described_class::DEFAULT_VALIDATION_ERROR_FIELD, level: :error, title: nil, index: 0|
      describe 'validation errors' do
        subject(:errors) { result[:validation_errors] }

        specify { expect(errors).to be_one }

        specify do
          expect(errors.first).to include(field: field, level: level, message: message, title: title || anything, index: index)
        end
      end
    end

    shared_examples 'checks policy type' do
      context 'when policy type is not provided' do
        let(:policy_type) { nil }

        it { expect(result[:status]).to eq(:error) }
        it { expect(result[:message]).to eq('Invalid policy') }
        it { expect(result[:details]).to match_array(['Invalid policy type']) }

        it_behaves_like 'sets validation errors', message: 'Invalid policy type'
      end

      context 'when policy type is invalid' do
        let(:policy_type) { 'invalid_policy_type' }

        it { expect(result[:status]).to eq(:error) }
        it { expect(result[:message]).to eq('Invalid policy') }
        it { expect(result[:details]).to match_array(['Invalid policy type']) }

        it_behaves_like 'sets validation errors', message: 'Invalid policy type'
      end

      context 'when policy type is valid' do
        it { expect(result[:status]).to eq(:success) }
      end
    end

    shared_examples 'checks policy name' do
      context 'when policy name is not provided' do
        let(:name) { nil }

        it { expect(result[:status]).to eq(:error) }
        it { expect(result[:message]).to eq('Invalid policy') }
        it { expect(result[:details]).to match_array(['Empty policy name']) }

        it_behaves_like 'sets validation errors', message: 'Empty policy name'
      end

      context 'when policy name is invalid' do
        let(:name) { '' }

        it { expect(result[:status]).to eq(:error) }
        it { expect(result[:message]).to eq('Invalid policy') }
        it { expect(result[:details]).to match_array(['Empty policy name']) }

        it_behaves_like 'sets validation errors', message: 'Empty policy name'
      end

      context 'when policy name is valid' do
        it { expect(result[:status]).to eq(:success) }
      end
    end

    shared_examples 'checks if branches are provided in rule' do
      context 'when rule has agents defined' do
        let(:rule) do
          {
            agents: {
              production: {}
            },
            branches: branches
          }
        end

        context 'when branches are missing' do
          let(:branches) { nil }

          it { expect(result[:status]).to eq(:success) }
        end

        context 'when branches are provided' do
          let(:branches) { ['master'] }

          it { expect(result[:status]).to eq(:success) }
        end
      end

      context 'when rule does not have agents defined' do
        let(:rule) do
          {
            branches: branches
          }
        end

        context 'when branches and branch_type are missing' do
          using RSpec::Parameterized::TableSyntax

          where(:policy_type, :branches, :branch_type, :status, :details, :field) do
            'approval_policy'                    | nil | nil | :success | nil                                                     | nil
            'pipeline_execution_policy'          | nil | nil | :success | nil                                                     | nil
            'pipeline_execution_schedule_policy' | nil | nil | :success | nil                                                     | nil
            'vulnerability_management_policy'    | nil | nil | :success | nil                                                     | nil
            'scan_execution_policy'              | nil | nil | :error   | ['Policy cannot be enabled without branch information'] | :branches
          end

          with_them do
            before do
              rule[:branches] = branches if branches
              rule[:branch_type] = branch_type if branch_type
            end

            it { expect(result[:status]).to eq(status) }
            it { expect(result[:details]).to eq(details) }

            it_behaves_like 'sets validation errors', field: :branches, message: 'Policy cannot be enabled without branch information' do
              before do
                skip if status != :error
              end
            end

            it_behaves_like 'checks only if policy is enabled'
          end
        end

        context 'when branches are provided' do
          let(:branches) { ['master'] }

          it { expect(result[:status]).to eq(:success) }
        end
      end
    end

    shared_examples 'checks if branches are defined in the project' do
      context 'when rule has agents defined' do
        let(:rule) do
          {
            agents: {
              production: {}
            },
            branches: branches
          }
        end

        context 'when branches are defined for project' do
          let(:branches) { ['master'] }

          it { expect(result[:status]).to eq(:success) }
        end

        context 'when branches are not defined for project' do
          let(:branches) { ['non-existing-branch'] }

          it { expect(result[:status]).to eq(:success) }
        end

        context 'when pattern does not match any branch defined for project' do
          let(:branches) { ['master', 'production-*', 'test-*'] }

          it { expect(result[:status]).to eq(:success) }
        end
      end

      context 'when rule does not have agents defined' do
        let(:rule) do
          {
            branches: branches
          }
        end

        context 'when branches are defined for project' do
          let(:branches) { ['master'] }

          it { expect(result[:status]).to eq(:success) }
        end

        context 'when branches are not defined for project' do
          let(:branches) { ['non-exising-branch'] }

          it { expect(result[:status]).to eq(:error) }
          it { expect(result[:message]).to eq('Invalid policy') }
          it { expect(result[:details]).to match_array(['Policy cannot be enabled for non-existing branches (non-exising-branch)']) }

          it_behaves_like 'checks only if policy is enabled'

          context 'with pipeline_execution_policy' do
            let(:policy_type) { :pipeline_execution_policy }

            it { expect(result[:status]).to eq(:success) }
          end
        end

        context 'when branches are defined as pattern' do
          context 'when pattern matches at least one branch defined for project' do
            let(:branches) { ['*'] }

            it { expect(result[:status]).to eq(:success) }
          end

          context 'when pattern does not match any branch defined for project' do
            let(:branches) { ['master', 'production-*', 'test-*'] }

            it { expect(result[:status]).to eq(:error) }
            it { expect(result[:message]).to eq('Invalid policy') }
            it { expect(result[:details]).to match_array(['Policy cannot be enabled for non-existing branches (production-*, test-*)']) }

            it_behaves_like 'checks only if policy is enabled'
          end
        end
      end

      context 'when policy has no rules' do
        let(:rules) { [] }

        it { expect(result[:status]).to eq(:success) }
      end
    end

    shared_examples 'checks if required approvals exceed eligible approvers' do
      context "when policy_type is approval_policy" do
        let(:policy_type) { 'approval_policy' }
        let_it_be(:user) { create(:user) }

        before_all do
          ::Gitlab::Database.allow_cross_joins_across_databases(url:
            "https://gitlab.com/gitlab-org/gitlab/-/issues/422405") do
            container.users.delete_all
          end

          container.add_developer(user)
        end

        before do
          policy[:actions] = [action]
        end

        shared_examples 'fails validation' do
          specify do
            expect(result).to include(status: :error,
              message: 'Invalid policy',
              details: ['Required approvals exceed eligible approvers.'])
          end

          it_behaves_like 'sets validation errors',
            field: :actions,
            message: 'Required approvals exceed eligible approvers.',
            title: 'Logic error',
            index: 0
        end

        shared_examples 'passes validation' do
          specify do
            expect(result).to eq(status: :success)
          end
        end

        context 'when removing policy' do
          let(:operation) { :remove }

          let(:action) do
            {
              type: 'require_approval',
              user_approvers: [user.username],
              approvals_required: 42
            }
          end

          it_behaves_like 'passes validation'
        end

        context 'with multiple actions' do
          subject(:errors) { result[:validation_errors] }

          let(:action) do
            {
              type: 'require_approval',
              user_approvers: [user.username]
            }
          end

          before do
            policy[:actions] = [action, action]
          end

          context 'with user_approvers with exceeding approvals_required' do
            before do
              action[:approvals_required] = 2
            end

            it 'fails validation for multiple errors' do
              expect(errors.length).to eq(2)
              expect(errors[0]).to include(field: :actions, level: :error, message: 'Required approvals exceed eligible approvers.', title: 'Logic error', index: 0)
              expect(errors[1]).to include(field: :actions, level: :error, message: 'Required approvals exceed eligible approvers.', title: 'Logic error', index: 1)
            end
          end

          context 'with sufficient approvals_required' do
            before do
              action[:approvals_required] = 1
            end

            it_behaves_like 'passes validation'
          end
        end

        context 'with user_approvers' do
          let(:action) do
            {
              type: 'require_approval',
              user_approvers: [user.username]
            }
          end

          context 'with exceeding approvals_required' do
            before do
              action[:approvals_required] = 2
            end

            it_behaves_like 'fails validation'
          end

          context 'with sufficient approvals_required' do
            before do
              action[:approvals_required] = 1
            end

            it_behaves_like 'passes validation'
          end
        end

        context 'with group_approvers' do
          let_it_be(:other_user) { create(:user) }
          let_it_be(:group) { create(:group, developers: other_user) }
          let(:action) do
            {
              type: 'require_approval',
              group_approvers: [group.name]
            }
          end

          context 'with exceeding approvals_required' do
            before do
              action[:approvals_required] = 2
            end

            it_behaves_like 'fails validation'
          end

          context 'with sufficient approvals_required' do
            before do
              action[:approvals_required] = 1
            end

            it_behaves_like 'passes validation'
          end

          context 'with sufficient approvals_required through membership inheritance' do
            let(:subgroup) { create(:group, parent: group) }

            let(:action) do
              {
                type: 'require_approval',
                group_approvers: [subgroup.name],
                approvals_required: 1
              }
            end

            it_behaves_like 'passes validation'
          end
        end

        context 'with role_approvers' do
          let(:action) do
            {
              type: 'require_approval',
              role_approvers: %w[developer]
            }
          end

          context 'with exceeding approvals_required' do
            before do
              skip if container.is_a?(Group)

              action[:approvals_required] = 2
            end

            it_behaves_like 'fails validation'
          end

          context 'with sufficient approvals_required' do
            before do
              action[:approvals_required] = 1
            end

            it_behaves_like 'passes validation'
          end
        end

        context 'with custom role approvers' do
          let_it_be(:guest_role_admin_mr) do
            create(:member_role, :guest, :admin_merge_request, namespace: nil, organization: container.organization)
          end

          let!(:guest_with_role) do
            if container.is_a?(Group)
              create(:group_member, :guest, source: container, member_role: guest_role_admin_mr).user
            else
              create(:project_member, :guest, source: container, member_role: guest_role_admin_mr).user
            end
          end

          let(:action) do
            {
              type: 'require_approval',
              role_approvers: [guest_role_admin_mr.id]
            }
          end

          before do
            stub_licensed_features(custom_roles: true)
          end

          context 'with exceeding approvals_required' do
            before do
              skip if container.is_a?(Group)

              action[:approvals_required] = 2
            end

            it_behaves_like 'fails validation'
          end

          context 'with sufficient approvals_required' do
            before do
              action[:approvals_required] = 1
            end

            it_behaves_like 'passes validation'
          end

          context 'with sufficient approvals_required through membership inheritance' do
            before do
              skip if container.is_a?(Group)
              container.update!(group: parent_group)
              action[:approvals_required] = 1
            end

            let(:parent_group) { create(:group) }
            let!(:guest_with_role) do
              create(:group_member, :guest, source: parent_group, member_role: guest_role_admin_mr).user
            end

            it_behaves_like 'passes validation'
          end
        end

        context 'with compound approvals' do
          let_it_be(:group) { create(:group, developers: user) }
          let_it_be(:other_user) { create(:user) }
          let(:action) do
            {
              type: 'require_approval',
              group_approvers: [group.name],
              user_approvers: [other_user.username]
            }
          end

          before_all do
            container.add_developer(other_user)
          end

          context 'with exceeding approvals_required' do
            before do
              action[:approvals_required] = 3
            end

            it_behaves_like 'fails validation'
          end

          context 'with sufficient approvals_required' do
            before do
              action[:approvals_required] = 2
            end

            it_behaves_like 'passes validation'
          end
        end
      end
    end

    shared_examples 'checks if branches exist for the provided branch_type' do
      let(:rule) do
        {
          branch_type: branch_type
        }
      end

      let(:error_message_default_unprotected) do
        "This merge request approval policy targets the default branch, " \
          "but the default branch is not protected in this project. " \
          "To set up this policy, the default branch must be protected."
      end

      let(:error_message_non_existing) do
        "Branch types don't match any existing branches."
      end

      with_them do
        it { expect(result[:status]).to eq(status) }

        it 'returns a corresponding error message for error case' do
          if status == :error
            expect(result[:details]).to eq([expected_error_message])
          else
            expect(result[:details]).to be_nil
          end
        end

        it_behaves_like 'checks only if policy is enabled'
      end
    end

    shared_examples 'checks if timezone is valid' do
      context 'when timezone is not provided' do
        it { expect(result[:status]).to eq(:success) }
      end

      context 'when timezone is provided' do
        let(:rule) do
          {
            branches: ['master'],
            cadence: '0 0 * * *',
            timezone: timezone
          }
        end

        context 'when timezone is valid' do
          let(:timezone) { 'Europe/Amsterdam' }

          it { expect(result[:status]).to eq(:success) }
        end

        context 'when timezone valid ActiveSupport::TimeZone, but not TZInfo::Timezone' do
          let(:timezone) { 'Pacific Time (US & Canada)' }

          it_behaves_like 'sets validation errors', field: :timezone, message: 'Timezone is invalid'

          it { expect(result[:status]).to eq(:error) }
          it { expect(result[:details]).to match_array(['Timezone is invalid']) }
        end

        context 'when timezone is empty string' do
          let(:timezone) { '' }

          it_behaves_like 'sets validation errors', field: :timezone, message: 'Timezone is invalid'

          it { expect(result[:status]).to eq(:error) }
          it { expect(result[:details]).to match_array(['Timezone is invalid']) }
        end

        context 'when timezone is invalid' do
          let(:timezone) { 'invalid' }

          it_behaves_like 'sets validation errors', field: :timezone, message: 'Timezone is invalid'

          it { expect(result[:status]).to eq(:error) }
          it { expect(result[:details]).to match_array(['Timezone is invalid']) }
        end
      end
    end

    shared_examples 'checks if cadence is valid' do
      context 'when cadence is provided' do
        let(:rule) do
          {
            branches: ['master'],
            cadence: cadence,
            timezone: 'Europe/Amsterdam'
          }
        end

        context 'when cadence is valid' do
          let(:cadence) { '0 0 * * *' }

          it { expect(result[:status]).to eq(:success) }
        end

        context 'when cadence is invalid' do
          let(:cadence) { '* * * * *' }

          it_behaves_like 'sets validation errors', field: :cadence, message: 'Cadence is invalid'

          it { expect(result[:status]).to eq(:error) }
          it { expect(result[:details]).to match_array(['Cadence is invalid']) }
        end
      end
    end

    shared_examples 'checks business_logic scan actions' do
      let(:rule) { { type: 'schedule', branches: ['master'], cadence: '0 0 * * *' } }
      let(:policy) do
        { type: policy_type, name: name, enabled: enabled, rules: rules, actions: [{ scan: 'business_logic' }] }
      end

      let(:unavailable_message) { 'Business logic scans are not available for this project or group' }

      before do
        stub_saas_features(gitlab_com_subscriptions: true)
        stub_feature_flags(bl_security_analyzer: container.root_ancestor)
        stub_licensed_features(business_logic: true, ai_features: true)
        # The flow is beta, so the top-level group must opt in to beta features.
        container.root_ancestor.namespace_settings.update!(experiment_features_enabled: true)
      end

      context 'when the analyzer is available for a schedule rule' do
        it { expect(result[:status]).to eq(:success) }
      end

      context 'when the bl_security_analyzer feature flag is disabled' do
        before do
          stub_feature_flags(bl_security_analyzer: false)
        end

        it { expect(result[:status]).to eq(:error) }
        it { expect(result[:details]).to match_array([unavailable_message]) }

        it_behaves_like 'sets validation errors', field: :actions,
          message: 'Business logic scans are not available for this project or group'
        it_behaves_like 'checks only if policy is enabled'
      end

      context 'when business_logic follows another action and the flag is disabled' do
        let(:policy) do
          { type: policy_type, name: name, enabled: enabled, rules: rules,
            actions: [{ scan: 'sast' }, { scan: 'business_logic' }] }
        end

        before do
          stub_feature_flags(bl_security_analyzer: false)
        end

        it { expect(result[:details]).to match_array([unavailable_message]) }
      end

      context 'when an action is malformed' do
        let(:policy) do
          { type: policy_type, name: name, enabled: enabled, rules: rules,
            actions: ['sast', nil, { scan: 'business_logic' }] }
        end

        before do
          stub_feature_flags(bl_security_analyzer: false)
        end

        it 'skips it and still checks the business_logic action' do
          expect(result[:details]).to match_array([unavailable_message])
        end
      end

      context 'when not on GitLab.com, even with the flag on' do
        before do
          stub_saas_features(gitlab_com_subscriptions: false)
        end

        it { expect(result[:status]).to eq(:error) }
        it { expect(result[:details]).to match_array([unavailable_message]) }
      end

      context 'when the business_logic license is not available' do
        before do
          stub_licensed_features(business_logic: false)
        end

        it { expect(result[:status]).to eq(:error) }
        it { expect(result[:details]).to match_array([unavailable_message]) }
      end

      context 'when the top-level group has not opted in to beta features' do
        before do
          container.root_ancestor.namespace_settings.update!(experiment_features_enabled: false)
        end

        it { expect(result[:status]).to eq(:error) }
        it { expect(result[:details]).to match_array([unavailable_message]) }
      end

      context 'when a rule is a pipeline rule' do
        let(:rules) { [rule, { type: 'pipeline', branches: ['master'] }] }

        it { expect(result[:status]).to eq(:error) }

        it_behaves_like 'sets validation errors', field: :rules,
          message: 'Business logic scans can only be used with schedule rules'
      end

      context 'when the policy is being removed' do
        let(:operation) { :remove }

        before do
          stub_feature_flags(bl_security_analyzer: false)
        end

        it { expect(result[:status]).to eq(:success) }
      end
    end

    shared_examples 'checks if vulnerability_age is valid' do
      let(:new_states) { %w[new_needs_triage newly_detected] }
      let(:new_and_previously_existing_states) { %w[detected new_needs_triage] }
      let(:previously_existing_states) { %w[detected confirmed resolved dismissed] }

      context "when policy_type is approval_policy" do
        let(:policy_type) { 'approval_policy' }

        context 'when vulnerability_age is not provided' do
          it { expect(result[:status]).to eq(:success) }
        end

        context 'when vulnerability_age is provided' do
          let(:rule) do
            {
              branches: ['master'],
              vulnerability_states: vulnerability_states,
              vulnerability_age: {
                value: 1,
                interval: 'day',
                operator: 'less_than'
              }
            }
          end

          where(:vulnerability_states, :status) do
            nil                                       | :error
            []                                        | :error
            ref(:new_states)                          | :error
            ref(:new_and_previously_existing_states)  | :success
            ref(:previously_existing_states)          | :success
          end

          with_them do
            it { expect(result[:status]).to eq(status) }

            it 'returns a corresponding error message for error case' do
              if status == :error
                expect(result[:details]).to contain_exactly(/Vulnerability age requires previously existing/)
              else
                expect(result[:details]).to be_nil
              end
            end

            it_behaves_like 'sets validation errors', field: :vulnerability_age, message: /Vulnerability age requires previously existing/ do
              before do
                skip if status != :error
              end
            end
          end
        end
      end
    end

    shared_examples 'checks if security_report_time_window is valid' do
      context "when policy_type is approval_policy" do
        let(:policy_type) { 'approval_policy' }

        context 'when security_report_time_window is not provided' do
          it { expect(result[:status]).to eq(:success) }
        end

        context 'when security_report_time_window is provided' do
          let(:policy) do
            {
              type: policy_type,
              name: name,
              enabled: enabled,
              rules: rules,
              policy_tuning: {
                security_report_time_window: security_report_time_window
              }
            }
          end

          context 'when security_report_time_window is valid' do
            where(:security_report_time_window, :status) do
              1      | :success
              60     | :success
              1440   | :success
              10080  | :success
            end

            with_them do
              it { expect(result[:status]).to eq(status) }
            end
          end

          context 'when security_report_time_window is invalid' do
            where(:security_report_time_window, :status) do
              0      | :error
              -1     | :error
              10081  | :error
              20000  | :error
            end

            with_them do
              it { expect(result[:status]).to eq(status) }
              it { expect(result[:message]).to eq('Invalid policy') }
              it { expect(result[:details]).to match_array(['Invalid security report time window']) }

              it_behaves_like 'sets validation errors', field: :security_report_time_window, message: 'Invalid security report time window'
            end
          end

          context 'when security_report_time_window is nil' do
            let(:security_report_time_window) { nil }

            it { expect(result[:status]).to eq(:success) }
          end

          context 'when security_report_time_window is empty string' do
            let(:security_report_time_window) { '' }

            it { expect(result[:status]).to eq(:success) }
          end
        end
      end

      context "when policy_type is not approval_policy" do
        let(:policy_type) { 'scan_execution_policy' }
        let(:policy) do
          {
            type: policy_type,
            name: name,
            enabled: enabled,
            rules: rules,
            policy_tuning: {
              security_report_time_window: 0
            }
          }
        end

        it { expect(result[:status]).to eq(:success) }
      end
    end

    shared_examples 'checks scan execution policy action limit' do
      let(:action) { { scan: 'container_scanning' } }
      let(:action_limit) { 2 }

      before do
        stub_application_setting(scan_execution_policies_action_limit: action_limit)
      end

      context 'when set to zero' do
        let(:action_limit) { 0 }

        before do
          policy[:actions] = [action] * 4
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when below limit' do
        before do
          policy[:actions] = [action]
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when equal to limit' do
        before do
          policy[:actions] = [action] * 2
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when exceeding limit' do
        before do
          policy[:actions] = [action] * 3
        end

        it { expect(result[:status]).to eq(:error) }

        it_behaves_like 'sets validation errors', message: "Policy exceeds the maximum of 2 actions"

        context 'with approval policy' do
          let(:policy_type) { 'approval_policy' }

          it { expect(result[:status]).to eq(:success) }
        end

        context 'when removing policy' do
          let(:operation) { :remove }

          it { expect(result[:status]).to eq(:success) }
        end
      end
    end

    shared_examples 'checks scan execution policy schedule limit' do
      let(:policy_type) { 'scan_execution_policy' }
      let(:limit) { 2 }
      let(:rule) { { type: 'schedule', branch_type: 'default' } }

      before do
        allow(Gitlab::CurrentSettings).to receive(:scan_execution_policies_schedule_limit).and_return(limit)
      end

      context 'when below limit' do
        before do
          policy[:rules] = [rule]
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when exceeding limit' do
        before do
          policy[:rules] = [rule] * (limit + 1)
        end

        it { expect(result[:status]).to eq(:error) }

        it_behaves_like 'sets validation errors', message: "Policy exceeds the maximum of 2 rule schedules"

        context 'when removing policy' do
          let(:operation) { :remove }

          it { expect(result[:status]).to eq(:success) }
        end
      end

      context 'when limit is zero' do
        let(:limit) { 0 }

        before do
          policy[:rules] = [rule] * (limit + 1)
        end

        it { expect(result[:status]).to eq(:success) }
      end
    end

    shared_examples 'checks pipeline execution schedule policy schedule limit' do
      let(:policy_type) { 'pipeline_execution_schedule_policy' }
      let(:limit) { Security::PipelineExecutionSchedulePolicy::SCHEDULES_PER_POLICY_LIMIT }
      let(:schedule) { build(:security_policy, :pipeline_execution_schedule_policy).content.fetch("schedules").first }

      context 'when below limit' do
        before do
          policy[:schedules] = [schedule]
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when exceeding limit' do
        before do
          policy[:schedules] = [schedule] * (limit + 1)
        end

        it { expect(result[:status]).to eq(:error) }

        it_behaves_like 'sets validation errors', message: "Policy exceeds the maximum of 1 pipeline execution schedules"

        context 'when removing policy' do
          let(:operation) { :remove }

          it { expect(result[:status]).to eq(:success) }
        end
      end
    end

    shared_examples 'checks scheduled pipeline execution policies per project limit' do
      let(:policy_type) { 'pipeline_execution_schedule_policy' }
      let(:limit) { Security::PipelineExecutionSchedulePolicy::POLICY_LIMIT }
      let(:existing_count) { 0 }
      let(:policy_configuration) { instance_double(Security::OrchestrationPolicyConfiguration) }

      before do
        allow(container).to receive(:security_orchestration_policy_configuration).and_return(policy_configuration)
        allow(policy_configuration)
          .to receive(:pipeline_execution_schedule_policy)
          .and_return(Array.new(existing_count) { |i| { name: "existing #{i}" } })
      end

      context 'when below the limit' do
        let(:existing_count) { limit - 1 }

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when at the limit' do
        let(:existing_count) { limit }

        context 'when appending a new policy' do
          it { expect(result[:status]).to eq(:error) }

          it_behaves_like 'sets validation errors',
            message: "Security policy project exceeds the maximum of #{Security::PipelineExecutionSchedulePolicy::POLICY_LIMIT} scheduled pipeline execution policies"

          context 'when the new policy is disabled' do
            let(:enabled) { false }

            it 'still rejects the append because the cap is project-level' do
              expect(result[:status]).to eq(:error)
            end

            it_behaves_like 'sets validation errors',
              message: "Security policy project exceeds the maximum of #{Security::PipelineExecutionSchedulePolicy::POLICY_LIMIT} scheduled pipeline execution policies"
          end
        end

        context 'when replacing an existing policy' do
          let(:operation) { :replace }

          it { expect(result[:status]).to eq(:success) }
        end

        context 'when removing a policy' do
          let(:operation) { :remove }

          it { expect(result[:status]).to eq(:success) }
        end
      end
    end

    shared_examples 'checks pipeline execution schedule policy branches limit' do
      let(:policy_type) { 'pipeline_execution_schedule_policy' }
      let(:limit) { Security::PipelineExecutionSchedulePolicy::BRANCHES_PER_POLICY_LIMIT }
      let(:base_schedule) do
        { type: "daily", start_time: "00:00", time_window: { value: 4000, distribution: 'random' } }
      end

      context 'with no branches (defaults to the project default branch)' do
        before do
          policy[:schedules] = [base_schedule]
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when at the limit' do
        before do
          policy[:schedules] = [base_schedule.merge(branches: Array.new(limit) { |i| "branch-#{i}" })]
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when exceeding the limit' do
        before do
          policy[:schedules] = [base_schedule.merge(branches: Array.new(limit + 1) { |i| "branch-#{i}" })]
        end

        it { expect(result[:status]).to eq(:error) }

        it_behaves_like 'sets validation errors',
          field: :branches,
          message: "Policy exceeds the maximum of #{Security::PipelineExecutionSchedulePolicy::BRANCHES_PER_POLICY_LIMIT} branches per schedule"

        context 'when removing policy' do
          let(:operation) { :remove }

          it { expect(result[:status]).to eq(:success) }
        end
      end
    end

    shared_examples 'checks pipeline execution schedule policy time_window' do
      let(:policy_type) { 'pipeline_execution_schedule_policy' }
      let(:max) { described_class::PIPELINE_EXECUTION_SCHEDULE_TIME_WINDOW_MAX_SECONDS }

      context 'when time_window.value is at the maximum' do
        before do
          policy[:schedules] = [{ time_window: { value: max, distribution: 'random' } }]
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when time_window.value exceeds the maximum' do
        before do
          policy[:schedules] = [{ time_window: { value: max + 1, distribution: 'random' } }]
        end

        it { expect(result[:status]).to eq(:error) }

        it 'returns a friendly first detail message with max_days calculated from the constant' do
          expected_max_days = (max / 1.day).round
          expect(result[:details].first).to include("approximately #{expected_max_days} days")
        end

        it 'returns a path-based second detail message' do
          expect(result[:details].second).to include("property '/pipeline_execution_schedule_policy/0/schedules/0/time_window/value' is invalid")
        end

        it_behaves_like 'sets validation errors', field: :time_window, message: /\d+ days/

        context 'when removing policy' do
          let(:operation) { :remove }

          it { expect(result[:status]).to eq(:success) }
        end
      end

      context 'when time_window is absent' do
        before do
          policy[:schedules] = [{ type: 'daily', start_time: '00:00' }]
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when time_window.value is nil' do
        before do
          policy[:schedules] = [{ time_window: { value: nil, distribution: 'random' } }]
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when time_window.value is a non-numeric string' do
        before do
          policy[:schedules] = [{ time_window: { value: '9999999', distribution: 'random' } }]
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when policy type is not pipeline_execution_schedule_policy' do
        let(:policy_type) { 'scan_execution_policy' }

        before do
          policy[:schedules] = [{ time_window: { value: max + 1, distribution: 'random' } }]
        end

        it { expect(result[:status]).to eq(:success) }
      end
    end

    shared_examples 'checks merge request approval policy action limit' do
      let(:policy_type) { 'approval_policy' }
      let(:limit) { Security::ScanResultPolicy::APPROVERS_ACTIONS_LIMIT }
      let_it_be(:group) { create(:group) }
      let_it_be(:other_user) { create(:user) }
      let(:action) do
        {
          type: 'require_approval',
          group_approvers: [group.name],
          user_approvers: [other_user.username]
        }
      end

      context 'when below limit' do
        before do
          policy[:actions] = [action]
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'without actions' do
        before do
          policy[:actions] = nil
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when equals to a limit' do
        before do
          policy[:actions] = [action] * limit
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when exceeding limit' do
        before do
          policy[:actions] = [action] * (limit + 1)
        end

        it { expect(result[:status]).to eq(:error) }

        it_behaves_like 'sets validation errors', message: "Policy exceeds the maximum of 5 approver actions"

        context 'with scan execution policy' do
          let(:policy_type) { 'scan_execution_policy' }

          it { expect(result[:status]).to eq(:success) }
        end
      end
    end

    shared_examples 'pipeline execution policy validation' do
      let(:policy_type) { 'pipeline_execution_policy' }
      let(:name) { 'New policy' }
      let(:policy) do
        attributes_for(:pipeline_execution_policy).merge(type: policy_type, name: name, enabled: enabled)
      end

      it { expect(result[:status]).to eq(:success) }
    end

    context 'when the policy is a dependency firewall policy with a package_version rule' do
      let_it_be(:container) { create(:project) }

      let(:policy_type) { 'dependency_firewall_policy' }
      let(:rules) { [{ type: 'package_version', denied: [{ name: 'lodash', version: version }] }] }

      context 'when the version is exact, a valid range or a valid wildcard' do
        where(:version) do
          ['4.17.20', 'v1.2.3', '1.0.0-SNAPSHOT', '1.x-dev', '>=1.0.0 <2.0.0', '= 1.2.3', '>=1.0.0 <=1.0.0',
            '>=1.0.0-final <1.0.0', '>=1.0.2, <=1.0.5', '>=1.0.2,<=1.0.5', '>=1.0.0 , <2.0.0',
            '*', '1.*', '1.3.*', 'v1.*']
        end

        with_them do
          it { expect(result[:status]).to eq(:success) }
        end
      end

      context 'when the version is not a string' do
        let(:version) { 1.2 }

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when a denied entry is not a hash' do
        let(:rules) { [{ type: 'package_version', denied: denied }] }

        where(:denied) { [[['lodash']], ['lodash'], [[nil]]] }

        with_them do
          it { expect(result[:status]).to eq(:success) }
        end
      end

      context 'when the version is invalid' do
        where(:version) do
          ['', '>=', '<1.0.0 || >=2.0.0', '^1.2.0', '!=1.5.0', '1.0.0 - 2.0.0',
            '1.x', '=1.x', '>=1.X.0 <2.0.0', '=x', '>=dev-master', '>=1.0.2,', '>=1.0.2,,<=1.0.5', ',>=1.0.2',
            '1.0.2,1.0.5', '=1.x,<2.0.0', '1.*.3', '1.3*', '*.3', '1..*', '1.x.*', '**', 'v*', '>=1.*', '1.* <2.0.0']
        end

        with_them do
          it { expect(result[:status]).to eq(:error) }

          it_behaves_like 'sets validation errors',
            message: 'Invalid package version. Use an exact version, such as 4.17.20, a wildcard at the end, ' \
              'such as 1.*, or <, <=, >, >=, or = comparisons separated by spaces or commas, such as >=1.0.0 <2.0.0.'
        end
      end

      context 'when a package type cannot read the range' do
        where(:version) do
          ['<2.0rc1', '<1.0.post1', '<2.32.0.dev0', '<7.0.0.rc1', '<2.0.0.RELEASE', '>=1.0~', '>2.0.0.RELEASE <1.0.0']
        end

        with_them do
          it { expect(result[:status]).to eq(:error) }

          it_behaves_like 'sets validation errors',
            message: 'Invalid package version range. Use plain version numbers that every package type can read, ' \
              'such as >=1.0.0 <2.0.0.'
        end
      end

      context 'when the range can never match' do
        where(:version) do
          ['>2.0.0 <1.0.0', '>=1.0.0 <1.0.0', '>1.0.0 <=1.0.0', '=1.0.0 =2.0.0', '>2.0.0, <1.0.0']
        end

        with_them do
          it { expect(result[:status]).to eq(:error) }

          it_behaves_like 'sets validation errors',
            message: 'A package version range can never match. Check that all of its comparisons can be true at once.'
        end
      end

      context 'when a later entry or rule is invalid' do
        where(:rules) do
          [
            [[{ type: 'package_version', denied: [{ name: 'lodash', version: '4.17.20' }, { name: 'redis', version: '^1.2.0' }] }]],
            [[{ type: 'license', denied: [{ name: 'MIT' }] }, { type: 'package_version', denied: [{ name: 'redis', version: '1.*.3' }] }]]
          ]
        end

        with_them do
          it { expect(result[:status]).to eq(:error) }
        end
      end

      context 'when the policy is being removed' do
        let(:operation) { :remove }

        where(:version) { ['^1.2.0', '>2.0.0 <1.0.0'] }

        with_them do
          it { expect(result[:status]).to eq(:success) }
        end
      end

      context 'when dependency_firewall_package_version is disabled' do
        let(:version) { '^1.2.0' }

        before do
          stub_feature_flags(dependency_firewall_package_version: false)
        end

        it { expect(result[:status]).to eq(:success) }
      end

      context 'when another rule type uses the same version string' do
        let(:rules) { [{ type: 'license', denied: [{ name: 'MIT', version: '>=' }] }] }

        it { expect(result[:status]).to eq(:success) }
      end

      it_behaves_like 'checks only if policy is enabled' do
        let(:version) { '>=' }
      end
    end

    context 'when project or namespace is not provided' do
      let_it_be(:container) { nil }

      it_behaves_like 'checks policy type'
      it_behaves_like 'checks policy name'
      it_behaves_like 'checks if branches are provided in rule'
      it_behaves_like 'checks if timezone is valid'
      it_behaves_like 'checks if vulnerability_age is valid'
      it_behaves_like 'checks if security_report_time_window is valid'
      it_behaves_like 'checks if cadence is valid'
      it_behaves_like 'checks scan execution policy action limit'
      it_behaves_like 'checks scan execution policy schedule limit'
      it_behaves_like 'checks pipeline execution schedule policy schedule limit'
      it_behaves_like 'checks pipeline execution schedule policy branches limit'
      it_behaves_like 'checks pipeline execution schedule policy time_window'
      it_behaves_like 'checks merge request approval policy action limit'

      context 'with a business_logic scan action' do
        let(:rule) { { type: 'schedule', branches: ['master'], cadence: '0 0 * * *' } }
        let(:policy) do
          { type: policy_type, name: name, enabled: enabled, rules: rules, actions: [{ scan: 'business_logic' }] }
        end

        it 'rejects the action because there is no container to check the analyzer for' do
          expect(result[:details]).to match_array(['Business logic scans are not available for this project or group'])
        end
      end
    end

    context 'when project is provided' do
      let_it_be(:default_branch) { 'master' }
      let_it_be(:protected_branch) { 'protected' }
      let_it_be(:unprotected_branch) { 'feature' }

      def setup_repository(project, branches)
        sha = project.repository.create_file(
          project.creator,
          "README.md",
          "",
          message: "initial commit",
          branch_name: branches.first)
        branches.each do |branch|
          project.repository.add_branch(project.creator, branch, sha)
        end
      end

      context 'when repository is empty' do
        let_it_be(:container, freeze: false) { create(:project, :empty_repo) }

        it_behaves_like 'checks policy type'
        it_behaves_like 'checks policy name'
        it_behaves_like 'checks if branches exist for the provided branch_type' do
          where(:policy_type, :branch_type, :status, :expected_error_message) do
            :scan_execution_policy | 'all' | :error | ref(:error_message_non_existing)
            :scan_execution_policy | 'protected' | :error | ref(:error_message_non_existing)
            :scan_execution_policy | 'default' | :error | ref(:error_message_non_existing)
            :scan_execution_policy | 'target_protected' | :success | nil
            :scan_execution_policy | 'target_default' | :success | nil
            :approval_policy | 'protected' | :error | ref(:error_message_non_existing)
            :approval_policy | 'default' | :error | ref(:error_message_non_existing)
          end
        end

        it_behaves_like 'pipeline execution policy validation'
      end

      context 'when project has a default protected branch' do
        let_it_be(:container, freeze: false) { create(:project, :repository) }

        before_all do
          container.protected_branches.create!(name: 'master')
        end

        # Business logic scans need a top-level group that opts in to beta features.
        context 'when the project is in a group' do
          let_it_be(:container, freeze: false) { create(:project, :repository, group: create(:group)) }

          it_behaves_like 'checks business_logic scan actions'
        end

        it_behaves_like 'checks policy type'
        it_behaves_like 'checks policy name'
        it_behaves_like 'checks if branches are provided in rule'
        it_behaves_like 'checks if branches are defined in the project'
        it_behaves_like 'checks if required approvals exceed eligible approvers'
        it_behaves_like 'checks if timezone is valid'
        it_behaves_like 'checks if cadence is valid'
        it_behaves_like 'checks if vulnerability_age is valid'
        it_behaves_like 'checks if security_report_time_window is valid'
        it_behaves_like 'checks scan execution policy action limit'
        it_behaves_like 'checks scan execution policy schedule limit'
        it_behaves_like 'checks pipeline execution schedule policy schedule limit'
        it_behaves_like 'checks scheduled pipeline execution policies per project limit'
        it_behaves_like 'checks pipeline execution schedule policy branches limit'
        it_behaves_like 'checks pipeline execution schedule policy time_window'
        it_behaves_like 'checks merge request approval policy action limit'
        it_behaves_like 'checks if branches exist for the provided branch_type' do
          where(:policy_type, :branch_type, :status) do
            :scan_execution_policy | 'all' | :success
            :scan_execution_policy | 'protected' | :success
            :scan_execution_policy | 'default' | :success
            :scan_execution_policy | 'target_protected' | :success
            :scan_execution_policy | 'target_default' | :success
            :approval_policy | 'protected' | :success
            :approval_policy | 'default' | :success
          end
        end

        it_behaves_like 'pipeline execution policy validation'
      end

      context 'when project has a non-default protected branch' do
        let_it_be(:container, freeze: false) { create(:project, :empty_repo) }

        before_all do
          setup_repository(container, [default_branch, protected_branch])
          container.protected_branches.create!(name: protected_branch)
        end

        it_behaves_like 'checks policy type'
        it_behaves_like 'checks policy name'
        it_behaves_like 'checks if branches are provided in rule'
        it_behaves_like 'checks if branches are defined in the project'
        it_behaves_like 'checks if required approvals exceed eligible approvers'
        it_behaves_like 'checks if timezone is valid'
        it_behaves_like 'checks if cadence is valid'
        it_behaves_like 'checks if vulnerability_age is valid'
        it_behaves_like 'checks if security_report_time_window is valid'
        it_behaves_like 'checks if branches exist for the provided branch_type' do
          where(:policy_type, :branch_type, :status, :expected_error_message) do
            :scan_execution_policy | 'all' | :success | nil
            :scan_execution_policy | 'protected' | :success | nil
            :scan_execution_policy | 'default' | :success | nil
            :scan_execution_policy | 'target_protected' | :success | nil
            :scan_execution_policy | 'target_default' | :success | nil
            :approval_policy | 'protected' | :success | nil
            :approval_policy | 'default' | :error | ref(:error_message_default_unprotected)
          end
        end

        it_behaves_like 'pipeline execution policy validation'
      end

      context 'when project has only a default unprotected branch' do
        let_it_be(:container, freeze: false) { create(:project, :empty_repo) }

        before_all do
          setup_repository(container, [unprotected_branch])
        end

        it_behaves_like 'checks policy type'
        it_behaves_like 'checks policy name'
        it_behaves_like 'checks if branches exist for the provided branch_type' do
          where(:policy_type, :branch_type, :status, :expected_error_message) do
            :scan_execution_policy | 'all' | :success | nil
            :scan_execution_policy | 'protected' | :error | ref(:error_message_non_existing)
            :scan_execution_policy | 'default' | :success | nil
            :scan_execution_policy | 'target_protected' | :success | nil
            :scan_execution_policy | 'target_default' | :success | nil
            :approval_policy | 'protected' | :error | ref(:error_message_non_existing)
            :approval_policy | 'default' | :error | ref(:error_message_default_unprotected)
          end

          context 'with multiple rules' do
            where(:branch_type1, :branch_type2, :status) do
              'protected' | 'default' | :error
              'all' | 'protected' | :error
              'all' | 'default' | :success
            end

            with_them do
              let(:rules) do
                [{ branch_type: branch_type1 }, { branch_type: branch_type2 }]
              end

              it { expect(result[:status]).to eq(status) }
            end
          end
        end

        it_behaves_like 'pipeline execution policy validation'
      end
    end

    context 'when namespace is provided' do
      let_it_be(:container, freeze: false) { create(:group) }

      it_behaves_like 'checks policy type'
      it_behaves_like 'checks policy name'
      it_behaves_like 'checks if branches are provided in rule'
      it_behaves_like 'checks if required approvals exceed eligible approvers'
      it_behaves_like 'checks if timezone is valid'
      it_behaves_like 'checks if cadence is valid'
      it_behaves_like 'checks if vulnerability_age is valid'
      it_behaves_like 'checks if security_report_time_window is valid'
      it_behaves_like 'checks scan execution policy action limit'
      it_behaves_like 'checks business_logic scan actions'
      it_behaves_like 'checks scan execution policy schedule limit'
      it_behaves_like 'checks pipeline execution schedule policy schedule limit'
      it_behaves_like 'checks scheduled pipeline execution policies per project limit'
      it_behaves_like 'checks pipeline execution schedule policy branches limit'
      it_behaves_like 'checks pipeline execution schedule policy time_window'
      it_behaves_like 'checks merge request approval policy action limit'

      it_behaves_like 'pipeline execution policy validation'

      context 'when policy_scope is present' do
        let_it_be(:framework_1) { create(:compliance_framework, namespace: container.root_ancestor) }
        let_it_be(:framework_2) { create(:compliance_framework, namespace: container.root_ancestor, name: 'SOX') }
        let_it_be(:invaild_framework) { create(:compliance_framework) }

        let(:policy) do
          {
            type: policy_type,
            name: name,
            policy_scope: policy_scope,
            enabled: enabled,
            rules: rules
          }
        end

        let(:policy_scope) do
          {
            compliance_frameworks: [
              { id: framework_1.id },
              { id: framework_2.id }
            ]
          }
        end

        context 'when policy_scope is empty' do
          let(:policy_scope) { {} }

          it { expect(result[:status]).to eq(:success) }
        end

        context 'when compliance_frameworks is empty' do
          let(:policy_scope) { { compliance_frameworks: [] } }

          it { expect(result[:status]).to eq(:success) }
        end

        context 'when compliance framework ids are valid' do
          it { expect(result[:status]).to eq(:success) }
        end

        context 'when compliance frameworks contain invalid ids' do
          let(:policy_scope) do
            {
              compliance_frameworks: [
                { id: framework_1.id },
                { id: invaild_framework.id }
              ]
            }
          end

          it_behaves_like 'sets validation errors', field: :compliance_frameworks, message: 'Invalid Compliance Framework ID(s)'
        end

        context 'with CSP namespace functionality' do
          include Security::PolicyCspHelpers

          let_it_be_with_refind(:container) { create(:group) }
          let_it_be(:csp_group) { create(:group) }
          let_it_be(:csp_framework_1) { create(:compliance_framework, namespace: csp_group) }
          let_it_be(:csp_framework_2) { create(:compliance_framework, namespace: csp_group, name: 'CSP SOX') }

          let_it_be(:invalid_group) { create(:group) }
          let_it_be(:invalid_framework) { create(:compliance_framework, namespace: invalid_group) }

          let_it_be(:framework_1) { create(:compliance_framework, namespace: container.root_ancestor) }
          let_it_be(:framework_2) { create(:compliance_framework, namespace: container.root_ancestor, name: 'SOX') }

          before do
            stub_csp_group(csp_group)
          end

          context 'when CSP namespace is nil' do
            before do
              stub_csp_group(nil)
            end

            context 'when using framework IDs that do not exist in current namespace' do
              let(:policy_scope) do
                {
                  compliance_frameworks: [
                    { id: invalid_framework.id }
                  ]
                }
              end

              it { expect(result[:status]).to eq(:error) }

              it_behaves_like 'sets validation errors', field: :compliance_frameworks, message: 'Invalid Compliance Framework ID(s)'
            end
          end

          context 'when CSP namespace is the same' do
            before do
              stub_csp_group(container.root_ancestor)
            end

            context 'when using valid framework IDs' do
              it { expect(result[:status]).to eq(:success) }
            end
          end

          context 'when CSP namespace is different from current namespace' do
            context 'when CSP namespace has no compliance frameworks' do
              let_it_be(:empty_csp_group) { create(:group) }

              before do
                stub_csp_group(empty_csp_group)
              end

              context 'when using framework IDs that only exist in current namespace' do
                it { expect(result[:status]).to eq(:success) }
              end

              context 'when using invalid framework IDs' do
                let(:policy_scope) do
                  {
                    compliance_frameworks: [
                      { id: invalid_framework.id }
                    ]
                  }
                end

                it { expect(result[:status]).to eq(:error) }

                it_behaves_like 'sets validation errors', field: :compliance_frameworks, message: 'Invalid Compliance Framework ID(s)'
              end
            end

            context 'when CSP namespace has compliance frameworks' do
              context 'when using framework IDs that exist only in CSP namespace' do
                let(:policy_scope) do
                  {
                    compliance_frameworks: [
                      { id: csp_framework_1.id }
                    ]
                  }
                end

                it { expect(result[:status]).to eq(:success) }
              end

              context 'when using framework IDs from both namespaces' do
                let(:policy_scope) do
                  {
                    compliance_frameworks: [
                      { id: framework_1.id },
                      { id: csp_framework_1.id }
                    ]
                  }
                end

                it { expect(result[:status]).to eq(:success) }
              end

              context 'when using mix of valid and invalid framework IDs' do
                let(:policy_scope) do
                  {
                    compliance_frameworks: [
                      { id: framework_1.id },
                      { id: csp_framework_1.id },
                      { id: invalid_framework.id }
                    ]
                  }
                end

                it { expect(result[:status]).to eq(:error) }

                it_behaves_like 'sets validation errors', field: :compliance_frameworks, message: 'Invalid Compliance Framework ID(s)'
              end
            end
          end
        end
      end
    end

    context 'with a dependency firewall policy' do
      let_it_be(:dfw_project) { create(:project) }

      let(:container) { dfw_project }
      let(:policy_type) { 'dependency_firewall_policy' }

      context 'when dependency_firewall_access is enabled' do
        it { expect(result[:status]).to eq(:success) }
      end

      context 'when dependency_firewall_access is disabled' do
        before do
          stub_feature_flags(dependency_firewall_access: false)
        end

        it 'rejects the policy type', :aggregate_failures do
          expect(result[:status]).to eq(:error)
          expect(result[:details]).to match_array(['Invalid policy type'])
        end

        context 'when the policy is disabled' do
          let(:enabled) { false }

          it 'rejects the policy type', :aggregate_failures do
            expect(result[:status]).to eq(:error)
            expect(result[:details]).to match_array(['Invalid policy type'])
          end
        end

        context 'when removing the policy' do
          let(:operation) { :remove }

          it 'rejects the policy type', :aggregate_failures do
            expect(result[:status]).to eq(:error)
            expect(result[:details]).to match_array(['Invalid policy type'])
          end
        end

        context 'with a disabled policy of another type' do
          let(:policy_type) { 'scan_execution_policy' }
          let(:enabled) { false }

          it { expect(result[:status]).to eq(:success) }
        end
      end
    end
  end
end
