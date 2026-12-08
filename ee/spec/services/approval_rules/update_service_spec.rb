# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ApprovalRules::UpdateService, feature_category: :code_review_workflow do
  let_it_be(:project, freeze: false) { create(:project) }
  let_it_be(:user) { project.creator }
  let(:approval_rule) { target.approval_rules.create!(name: 'foo', approvals_required: 2) }
  let_it_be(:container) { project }

  shared_examples 'editable' do
    let_it_be(:new_approvers) { create_list(:user, 2) }
    let_it_be(:new_groups) { create_list(:group, 2, :private) }

    context 'basic update action' do
      let(:result) do
        described_class.new(approval_rule, user, {
          name: 'security',
          approvals_required: 1,
          user_ids: new_approvers.map(&:id),
          group_ids: new_groups.map(&:id)
        }).execute
      end

      it 'updates approval, excluding non-eligible users and groups' do
        expect(result[:status]).to eq(:success)
        rule = result[:rule]

        expect(rule.name).to eq('security')
        expect(rule.approvals_required).to eq(1)
        expect(rule.users).to be_empty
        expect(rule.groups).to be_empty
      end

      it 'tracks update event via a usage counter' do
        expect(Gitlab::UsageDataCounters::MergeRequestActivityUniqueCounter)
          .to receive(:track_approval_rule_edited_action).once.with(user: user)

        result
      end
    end

    context 'when some users and groups are eligible' do
      before_all do
        container.add_reporter new_approvers.first
        new_groups.first.add_guest user
      end

      it 'creates and includes eligible users and groups' do
        result = described_class.new(approval_rule, user, {
          name: 'security',
          approvals_required: 1,
          user_ids: new_approvers.map(&:id),
          group_ids: new_groups.map(&:id)
        }).execute

        expect(result[:status]).to eq(:success)

        rule = result[:rule]

        expect(rule.name).to eq('security')
        expect(rule.approvals_required).to eq(1)
        expect(rule.users).to contain_exactly(new_approvers.first)
        expect(rule.groups).to contain_exactly(new_groups.first)
      end
    end

    context 'when existing groups are inaccessible to user' do
      let_it_be(:private_accessible_group) { create(:group, :private, guests: user) }
      let_it_be(:private_inaccessible_group) { create(:group, :private) }
      let_it_be(:new_group, freeze: false) { create(:group) }

      before do
        approval_rule.groups = [private_accessible_group, private_inaccessible_group]
      end

      context 'when remove_hidden_groups is false' do
        it 'preserves inaccessible groups' do
          result = described_class.new(approval_rule, user, {
            remove_hidden_groups: false,
            group_ids: [new_group.id]
          }).execute

          expect(result[:status]).to eq(:success)

          rule = result[:rule]

          expect(rule.groups).to contain_exactly(private_inaccessible_group, new_group)
        end
      end

      context 'when remove_hidden_groups is not specified' do
        it 'removes inaccessible groups' do
          result = described_class.new(approval_rule, user, {
            group_ids: [new_group.id]
          }).execute

          expect(result[:status]).to eq(:success)

          rule = result[:rule]

          expect(rule.groups).to contain_exactly(private_inaccessible_group, new_group)
        end
      end

      context 'when remove_hidden_groups is true' do
        it 'removes inaccessible groups' do
          result = described_class.new(approval_rule, user, {
            remove_hidden_groups: true,
            group_ids: [new_group.id]
          }).execute

          expect(result[:status]).to eq(:success)

          rule = result[:rule]

          expect(rule.groups).to contain_exactly(new_group)
        end
      end

      context 'when an inaccessible group is permitted and passed in again' do
        it 'keeps the group without adding it twice' do
          result = described_class.new(approval_rule, user, {
            permit_inaccessible_groups: true,
            group_ids: [private_inaccessible_group.id, new_group.id]
          }).execute

          expect(result[:status]).to eq(:success)
          expect(result[:rule].groups).to contain_exactly(private_inaccessible_group, new_group)
        end
      end
    end

    context 'when validation fails' do
      it 'returns error message' do
        result = described_class.new(approval_rule, user, {
          name: nil,
          approvals_required: 1
        }).execute

        expect(result[:status]).to eq(:error)
      end
    end

    context 'when user does not have right to edit' do
      let(:user) { create(:user) }

      it 'returns error message' do
        result = described_class.new(approval_rule, user, {
          approvals_required: 1
        }).execute

        expect(result[:status]).to eq(:error)
        expect(result[:message]).to include('Prohibited')
      end

      it 'checks the update_approval_rule ability against the rule' do
        allow(Ability).to receive(:allowed?).and_call_original
        expect(Ability).to receive(:allowed?)
          .with(user, :update_approval_rule, approval_rule)
          .and_call_original

        described_class.new(approval_rule, user, { approvals_required: 1 }).execute
      end
    end
  end

  shared_examples_for 'invokes compliance standards adherence workers' do
    it 'invokes ComplianceManagement::Standards::Gitlab::AtLeastTwoApprovalsWorker' do
      expect(::ComplianceManagement::Standards::Gitlab::AtLeastTwoApprovalsWorker)
        .to receive(:perform_async).with({ 'project_id' => approval_rule.project.id, 'user_id' => user.id })
                                   .and_call_original

      described_class.new(approval_rule, user, {
        name: 'security',
        approvals_required: 1
      }).execute
    end

    it 'invokes ComplianceManagement::Standards::Soc2::AtLeastOneNonAuthorApprovalWorker' do
      expect(::ComplianceManagement::Standards::Soc2::AtLeastOneNonAuthorApprovalWorker)
        .to receive(:perform_async).with({ 'project_id' => approval_rule.project.id, 'user_id' => user.id })
                                   .and_call_original

      described_class.new(approval_rule, user, {
        name: 'security',
        approvals_required: 1
      }).execute
    end
  end

  context 'when target is project' do
    let(:target) { project }

    it_behaves_like "editable"

    it_behaves_like "invokes compliance standards adherence workers"

    context 'when a concurrent update inserts a group after the groups association was loaded' do
      let_it_be(:group) { create(:group, :private, guests: user) }

      before do
        approval_rule.groups.load
        ApprovalRules::ApprovalProjectRulesGroup.create!(approval_project_rule: approval_rule, group: group)
      end

      it 'keeps the existing group instead of raising a duplicate key error' do
        result = described_class.new(approval_rule, user, group_ids: [group.id]).execute

        expect(result[:status]).to eq(:success)
        expect(approval_rule.reload.groups).to contain_exactly(group)
      end

      it 'retries only once when the update keeps failing' do
        allow(approval_rule).to receive(:update).and_raise(ActiveRecord::RecordNotUnique)

        expect { described_class.new(approval_rule, user, group_ids: [group.id]).execute }
          .to raise_error(ActiveRecord::RecordNotUnique)
        expect(approval_rule).to have_received(:update).twice
      end

      it 'raises the original error when the rule itself was deleted concurrently' do
        allow(approval_rule).to receive(:update) do
          approval_rule.class.where(id: approval_rule.id).delete_all
          raise ActiveRecord::InvalidForeignKey
        end

        expect { described_class.new(approval_rule, user, group_ids: [group.id]).execute }
          .to raise_error(ActiveRecord::InvalidForeignKey)
        expect(approval_rule).to have_received(:update).once
      end
    end

    context 'when params go stale between resolving them and the update' do
      let_it_be(:group) { create(:group, :private, guests: user) }

      def stub_concurrent_write_before_first_update
        written = false

        allow(approval_rule).to receive(:update).and_wrap_original do |original, params|
          unless written
            written = true
            yield
          end

          original.call(params)
        end
      end

      it 'keeps a hidden group added concurrently' do
        hidden_group = create(:group, :private)
        approval_rule.groups.load
        stub_concurrent_write_before_first_update do
          [group, hidden_group].each do |added_group|
            ApprovalRules::ApprovalProjectRulesGroup.create!(approval_project_rule: approval_rule, group: added_group)
          end
        end

        result = described_class.new(approval_rule, user, group_ids: [group.id]).execute

        expect(result[:status]).to eq(:success)
        expect(approval_rule.reload.groups).to contain_exactly(group, hidden_group)
      end

      it 'drops a group deleted concurrently and keeps the rest' do
        deleted_group = create(:group, :private, guests: user)
        stub_concurrent_write_before_first_update { Group.id_in(deleted_group.id).delete_all }

        result = described_class.new(approval_rule, user, group_ids: [group.id, deleted_group.id]).execute

        expect(result[:status]).to eq(:success)
        expect(approval_rule.reload.groups).to contain_exactly(group)
        expect(approval_rule).to have_received(:update).twice
      end
    end

    context 'when protected_branch_ids param is present' do
      let(:protected_branch) { create(:protected_branch, project: target) }

      subject(:result) do
        described_class.new(
          approval_rule,
          user,
          protected_branch_ids: [protected_branch.id]
        ).execute
      end

      context 'and multiple approval rules is enabled' do
        before do
          stub_licensed_features(multiple_approval_rules: true)
        end

        it 'associates the approval rule to the protected branch' do
          expect(result[:status]).to eq(:success)
          expect(result[:rule].protected_branches).to eq([protected_branch])
        end

        context 'when the protected branch is deleted after it was loaded' do
          let(:other_branch) { create(:protected_branch, project: target) }

          before do
            deleted = false

            allow(approval_rule).to receive(:update).and_wrap_original do |original, params|
              unless deleted
                deleted = true
                params[:protected_branches].to_a
                protected_branch.delete
              end

              original.call(params)
            end
          end

          it 'raises instead of widening the rule to all branches when it was the only branch' do
            expect { result }.to raise_error(ActiveRecord::InvalidForeignKey)
            expect(approval_rule).to have_received(:update).once
          end

          it 'skips the deleted branch and keeps the others' do
            response = described_class.new(
              approval_rule, user, protected_branch_ids: [protected_branch.id, other_branch.id]
            ).execute

            expect(response[:status]).to eq(:success)
            expect(response[:rule].protected_branches).to contain_exactly(other_branch)
          end
        end

        context 'but user cannot administer project' do
          before do
            allow(Ability).to receive(:allowed?).and_call_original
            allow(Ability).to receive(:allowed?).with(user, :admin_project, target).and_return(false)
          end

          it 'does not associate the approval rule to the protected branch' do
            expect(result[:status]).to eq(:success)
            expect(result[:rule].protected_branches).to be_empty
          end
        end

        context 'but protected branch is for another project' do
          let_it_be(:another_project, freeze: false) { create(:project) }
          let_it_be(:protected_branch, freeze: false) { create(:protected_branch, project: another_project) }

          it 'does not associate the approval rule to the protected branch' do
            expect(result[:status]).to eq(:success)
            expect(result[:rule].protected_branches).to be_empty
          end
        end
      end

      context 'and multiple approval rules is disabled' do
        it 'does not associate the approval rule to the protected branch' do
          expect(result[:status]).to eq(:success)
          expect(result[:rule].protected_branches).to be_empty
        end
      end
    end

    describe 'audit events' do
      let_it_be(:user, freeze: false) { create(:user) }
      let_it_be(:approver, freeze: false) { create(:user, name: 'Batman') }
      let_it_be(:new_approver, freeze: false) { create(:user, name: 'Spiderman') }
      let_it_be(:parent_group) { create(:group, owners: user) }
      let_it_be(:destination) { create(:audit_events_group_external_streaming_destination, group: parent_group) }
      let_it_be(:project, freeze: false) do
        create(:project, creator: user, group: parent_group, reporters: [approver, new_approver])
      end

      let_it_be(:group, freeze: false) { create(:group, name: 'Justice League') }
      let_it_be(:new_group, freeze: false) { create(:group, name: 'Avengers') }

      let(:approval_rule) do
        create(:approval_project_rule,
          name: 'Gotham',
          project: target,
          approvals_required: 2,
          users: [approver],
          groups: [group]
        )
      end

      context 'when licensed' do
        before do
          stub_licensed_features(audit_events: true)
          stub_licensed_features(external_audit_events: true)
        end

        context 'when rule update operation succeeds', :request_store do
          it 'logs an audit event' do
            expect do
              described_class.new(approval_rule, user, approvals_required: 1).execute
            end.to change { AuditEventReader.count }.by(1)
          end

          it_behaves_like 'sends correct event type in audit event stream' do
            let_it_be(:event_type) { 'update_approval_rules' }

            subject { described_class.new(approval_rule, user, approvals_required: 1).execute }
          end

          it 'audits the number of required approvals change' do
            described_class.new(approval_rule, user, approvals_required: 1).execute

            expect(AuditEventReader.last).to have_attributes(
              details: hash_including(change: 'number of required approvals', from: 2, to: 1)
            )
          end

          it 'audits the group addition to approval group' do
            described_class.new(approval_rule, user, group_ids: [group.id, new_group.id]).execute

            expect(AuditEventReader.last.details[:custom_message]).to eq(
              "Added Group Avengers to approval group on Gotham rule"
            )
          end

          it 'audits the group removal from approval group' do
            described_class.new(approval_rule, user, group_ids: []).execute

            expect(AuditEventReader.last.details[:custom_message]).to eq(
              "Removed Group Justice League from approval group on Gotham rule"
            )
          end

          it 'audits a group removal once when a stale group association forces a retry' do
            approval_rule.groups.load
            ApprovalRules::ApprovalProjectRulesGroup.create!(approval_project_rule: approval_rule, group: new_group)

            described_class.new(approval_rule, user, group_ids: [new_group.id]).execute

            messages = AuditEventReader.all.map { |event| event.details[:custom_message] }
            expect(messages.count("Removed Group Justice League from approval group on Gotham rule")).to eq(1)
          end

          it 'audits the user addition to approval group' do
            described_class.new(approval_rule, user, user_ids: [approver.id, new_approver.id]).execute

            expect(AuditEventReader.last.details[:custom_message]).to eq(
              "Added User Spiderman to approval group on Gotham rule"
            )
          end

          it 'audits the user removal from approval group' do
            described_class.new(approval_rule, user, user_ids: []).execute

            expect(AuditEventReader.last.details[:custom_message]).to eq(
              "Removed User Batman from approval group on Gotham rule"
            )
          end

          it 'audits the name change of a approval rule' do
            described_class.new(approval_rule, user, name: 'Avenger').execute

            expect(AuditEventReader.last).to have_attributes(
              author: user,
              entity: project,
              target_id: approval_rule.id,
              target_type: approval_rule.class.name,
              target_details: approval_rule.name,
              details: include(custom_message: "Changed name from Gotham to Avenger")
            )
          end

          context 'when changing target branch' do
            before do
              stub_licensed_features(multiple_approval_rules: true)
            end

            let(:protected_branch) { create(:protected_branch, project: target) }

            context 'when new target branch is applied' do
              subject(:execute) do
                described_class.new(
                  approval_rule,
                  user,
                  protected_branch_ids: [protected_branch.id]
                ).execute
              end

              it 'calls auditor with correct args' do
                expect(::Gitlab::Audit::Auditor).to receive(:audit).ordered.and_call_original

                expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
                  hash_including(
                    author: user,
                    name: 'update_approval_rules',
                    scope: project,
                    target: approval_rule,
                    message: "Changed target branch to #{protected_branch.name} branch"
                  )
                ).ordered

                execute
              end
            end

            context 'when target branch is changed to all branches' do
              before do
                approval_rule.update!(protected_branches: [protected_branch])
              end

              subject(:execute) do
                described_class.new(
                  approval_rule,
                  user,
                  protected_branch_ids: []
                ).execute
              end

              it 'calls auditor with correct args' do
                expect(::Gitlab::Audit::Auditor).to receive(:audit).ordered.and_call_original

                expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
                  hash_including(
                    author: user,
                    name: 'update_approval_rules',
                    scope: project,
                    target: approval_rule,
                    message: "Changed target branch to all branches"
                  )
                ).ordered

                execute
              end
            end

            context 'when target branch is changed to all protected branches' do
              subject(:execute) do
                described_class.new(
                  approval_rule,
                  user,
                  applies_to_all_protected_branches: true
                ).execute
              end

              it 'calls auditor with correct args' do
                expect(::Gitlab::Audit::Auditor).to receive(:audit).ordered.and_call_original

                expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
                  hash_including(
                    author: user,
                    name: 'update_approval_rules',
                    scope: project,
                    target: approval_rule,
                    message: "Changed target branch to all protected branches"
                  )
                ).ordered

                execute
              end
            end

            context 'when target branch is changed from all protected branches to a protected branch' do
              before do
                approval_rule.update!(applies_to_all_protected_branches: true)
              end

              subject(:execute) do
                described_class.new(
                  approval_rule,
                  user,
                  protected_branch_ids: [protected_branch.id],
                  applies_to_all_protected_branches: false
                ).execute
              end

              it 'calls auditor with correct args' do
                expect(::Gitlab::Audit::Auditor).to receive(:audit).ordered.and_call_original

                expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
                  hash_including(
                    author: user,
                    name: 'update_approval_rules',
                    scope: project,
                    target: approval_rule,
                    message: "Changed target branch to #{protected_branch.name} branch"
                  )
                ).ordered

                execute
              end
            end
          end
        end

        context 'when rule update operation fails', :request_store do
          context 'when user is added to approval group' do
            it 'does not log any audit event' do
              expect do
                described_class.new(approval_rule, user,
                  user_ids: [approver.id, new_approver.id],
                  approvals_required: ApprovalRuleLike::APPROVALS_REQUIRED_MAX + 1).execute
              end.not_to change { AuditEventReader.count }
            end
          end

          context 'when user is removed from approval group' do
            it 'does not log any audit event' do
              expect do
                described_class.new(approval_rule, user,
                  user_ids: [],
                  approvals_required: ApprovalRuleLike::APPROVALS_REQUIRED_MAX + 1).execute
              end.not_to change { AuditEventReader.count }
            end
          end

          it 'does not log any audit event' do
            allow(approval_rule).to receive(:update).and_return(false)

            expect do
              described_class.new(approval_rule, user, approvals_required: 1).execute
            end.not_to change { AuditEventReader.count }
          end
        end
      end

      context 'when not licensed' do
        before do
          stub_licensed_features(
            admin_audit_log: false,
            audit_events: false,
            extended_audit_events: false
          )
        end

        it 'does not log any audit event' do
          expect do
            described_class.new(approval_rule, user, approvals_required: 1).execute
          end.not_to change { AuditEventReader.count }
        end
      end
    end
  end

  context 'when target is merge request' do
    let_it_be(:target) { create(:merge_request, source_project: project, target_project: project) }

    it_behaves_like "editable"
    it_behaves_like "invokes compliance standards adherence workers"

    context 'when the rule is saved' do
      let(:merge_request) { target }

      it 'invalidates the approval check cache, then triggers the merge request subscriptions' do
        expect(MergeRequests::Mergeability::CheckApprovedService)
          .to receive(:new).with(merge_request: merge_request, params: {}).ordered.and_call_original
        expect(GraphqlTriggers).to receive(:merge_request_approval_state_updated).with(merge_request).ordered
        expect(GraphqlTriggers).to receive(:merge_request_merge_status_updated).with(merge_request).ordered

        described_class.new(approval_rule, user, approvals_required: 1).execute
      end
    end
  end

  describe 'cross-organization group isolation' do
    let_it_be(:organization) { create(:organization, :isolated) }
    let_it_be(:other_organization) { create(:organization) }
    let_it_be(:isolated_project, freeze: false) { create(:project, organization: organization) }
    let_it_be(:non_isolated_project, freeze: false) { create(:project, organization: other_organization) }
    let_it_be(:same_org_group) { create(:group, :private, organization: organization) }
    let_it_be(:cross_org_group) { create(:group, :private, organization: other_organization) }
    let_it_be(:actor) { create(:user, organization: organization) }

    before_all do
      isolated_project.add_maintainer(actor)
      non_isolated_project.add_maintainer(actor)
      same_org_group.add_developer(actor)
      cross_org_group.add_developer(actor)
    end

    context 'when the organization is isolated' do
      let(:approval_rule) { isolated_project.approval_rules.create!(name: 'iso-rule', approvals_required: 1) }

      it 'silently filters out groups from a different organization' do
        result = described_class.new(approval_rule, actor, {
          group_ids: [same_org_group.id, cross_org_group.id]
        }).execute

        expect(result).to be_success
        expect(result[:rule].groups).to contain_exactly(same_org_group)
      end
    end

    context 'when the organization is not isolated' do
      let(:approval_rule) { non_isolated_project.approval_rules.create!(name: 'open-rule', approvals_required: 1) }

      it 'allows groups from any organization' do
        result = described_class.new(approval_rule, actor, {
          permit_inaccessible_groups: true,
          group_ids: [cross_org_group.id, same_org_group.id]
        }).execute

        expect(result).to be_success
        expect(result[:rule].groups).to contain_exactly(cross_org_group, same_org_group)
      end
    end
  end

  context 'when target is a group' do
    let_it_be(:target) { create(:group) }
    let_it_be(:container) { target }
    let_it_be(:group_user) { create(:user) }
    let_it_be(:user) { group_user }

    before_all do
      target.add_owner(group_user)
    end

    it_behaves_like "editable"

    it 'does not invoke ComplianceManagement::Standards::Gitlab::AtLeastTwoApprovalsWorker' do
      expect(::ComplianceManagement::Standards::Gitlab::AtLeastTwoApprovalsWorker).not_to receive(:perform_async)

      described_class.new(approval_rule, user, {
        name: 'security',
        approvals_required: 1
      }).execute
    end

    it 'does not invoke ComplianceManagement::Standards::Soc2::AtLeastOneNonAuthorApprovalWorker' do
      expect(::ComplianceManagement::Standards::Soc2::AtLeastOneNonAuthorApprovalWorker).not_to receive(:perform_async)

      described_class.new(approval_rule, user, {
        name: 'security',
        approvals_required: 1
      }).execute
    end
  end
end
