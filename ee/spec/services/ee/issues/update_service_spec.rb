# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Issues::UpdateService, feature_category: :team_planning do
  let_it_be(:group, freeze: false) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, group: group) }
  let_it_be_with_reload(:issue) { create(:issue, project: project) }
  let_it_be(:namespace) { project.namespace }
  let_it_be(:epic, freeze: false) { create(:epic, group: group) }
  let_it_be(:non_member) { create(:user) }

  let_it_be(:author) { issue.author }
  let(:user) { author }

  describe 'execute' do
    before_all do
      project.add_reporter(author)
    end

    def update_issue(opts)
      described_class.new(container: project, current_user: user, params: opts).execute(issue)
    end

    context 'updating weight' do
      before_all { project.add_developer(author) }

      before do
        stub_licensed_features(issue_weights: true)

        issue.update!(weight: 1)
      end

      context 'when weight is changed' do
        it "triggers 'issuableWeightUpdated' for issuable weight update subscription" do
          expect(GraphqlTriggers).to receive(:issuable_weight_updated).with(issue).and_call_original

          update_issue(weight: nil)
        end
      end

      context 'when weight remains unchanged' do
        it "does not trigger 'issuableWeightUpdated' for issuable weight update subscription" do
          expect(GraphqlTriggers).not_to receive(:issuable_weight_updated)

          update_issue(weight: 1)
        end
      end

      context 'when weight param is not provided' do
        it "does not trigger 'issuableWeightUpdated' for issuable weight update subscription" do
          expect(GraphqlTriggers).not_to receive(:issuable_weight_updated)

          update_issue(title: "foobar")
        end
      end
    end

    context "when handling status" do
      let(:status) { build(:work_item_system_defined_status, :wont_do) }

      before_all { project.add_developer(author) }

      before do
        stub_licensed_features(work_item_status: true)
      end

      context "without status params" do
        let(:params) { {} }

        it 'creates current_status record' do
          expect { update_issue(params) }.not_to change { WorkItems::Statuses::CurrentStatus.count }
        end
      end

      context "with status params" do
        let(:params) { { status: status } }

        it 'creates current_status record' do
          expect { update_issue(params) }.to change { WorkItems::Statuses::CurrentStatus.count }.by(1)
        end
      end

      context "when the status is updated via params" do
        let_it_be_with_reload(:issue) { create(:issue, project: project) }

        let(:new_status) { build(:work_item_system_defined_status, :in_progress) }

        before do
          create(
            :work_item_current_status,
            work_item_id: issue.id,
            system_defined_status_id: build(:work_item_system_defined_status, :to_do).id
          )
          issue.association(:current_status).reset
        end

        it 'includes the status transition in the webhook changes payload' do
          old_status = issue.status_with_fallback

          update_issue(status: new_status)

          hook_data = issue.to_hook_data(user,
            old_associations: { status: old_status },
            action: 'update')

          status_change = hook_data[:changes][:status]
          expect(status_change[:previous]).to include('name' => 'To do', 'category' => :to_do)
          expect(status_change[:current]).to include('name' => 'In progress', 'category' => :in_progress)
        end
      end
    end

    context 'update health_status' do
      before_all { project.add_developer(author) }

      before do
        stub_licensed_features(issuable_health_status: true)

        issue.update!(health_status: :needs_attention)
      end

      context 'when health_status has changed' do
        it "triggers 'issuableHealthStatusUpdated' subscription" do
          expect(GraphqlTriggers).to receive(:issuable_health_status_updated).with(issue).and_call_original

          update_issue(health_status: :on_track)
        end
      end

      context 'when health_status remains unchanged' do
        it "does not trigger 'issuableHealthStatusUpdated' subscription" do
          expect(GraphqlTriggers).not_to receive(:issuable_health_status_updated)

          update_issue(health_status: :needs_attention)
        end
      end

      context 'when health_status param is not provided' do
        it "does not trigger 'issuableHealthStatusUpdated' subscription" do
          expect(GraphqlTriggers).not_to receive(:issuable_health_status_updated)

          update_issue(title: "foobar")
        end
      end
    end

    context 'refresh epic dates' do
      let_it_be(:cadence) { create(:iterations_cadence, group: group) }

      before do
        create(:epic_issue, epic: epic, issue: issue)
      end

      context 'updating milestone' do
        let_it_be(:milestone) { create(:milestone, project: project) }

        it 'calls UpdateDatesService' do
          expect(Epics::UpdateDatesService).to receive(:new).with([epic]).and_call_original.twice

          update_issue(milestone_id: milestone.id)
          update_issue(milestone_id: nil)
        end
      end

      context 'updating iteration' do
        let_it_be(:iteration) { create(:iteration, iterations_cadence: cadence) }

        context 'when issue does not already have an iteration' do
          it 'calls NotificationService#changed_iteration_issue' do
            expect_next_instance_of(NotificationService::Async) do |ns|
              expect(ns).to receive(:changed_iteration_issue)
            end

            update_issue(iteration: iteration)
          end

          it "triggers 'issuableIterationUpdated' for issuable iteration update subscription" do
            expect(GraphqlTriggers).to receive(:issuable_iteration_updated).with(issue).and_call_original

            update_issue(iteration: iteration)
          end
        end

        context 'when issue already has an iteration' do
          let_it_be(:old_iteration) { create(:iteration, iterations_cadence: cadence) }

          before do
            update_issue(iteration: old_iteration)
          end

          context 'when iteration remains unchanged' do
            it "does not trigger 'issuableIterationUpdated' for issuable iteration update subscription" do
              expect(GraphqlTriggers).not_to receive(:issuable_iteration_updated)

              update_issue(iteration: old_iteration)
            end
          end

          context 'setting to nil' do
            it 'calls NotificationService#removed_iteration_issue' do
              expect_next_instance_of(NotificationService::Async) do |ns|
                expect(ns).to receive(:removed_iteration_issue)
              end

              update_issue(iteration: nil)
            end
          end

          context 'setting to IssuableFinder::Params::NONE' do
            it 'calls NotificationService#removed_iteration_issue' do
              expect_next_instance_of(NotificationService::Async) do |ns|
                expect(ns).to receive(:removed_iteration_issue)
              end

              update_issue(sprint_id: IssuableFinder::Params::NONE)
            end

            it 'removes the iteration properly' do
              update_issue(sprint_id: IssuableFinder::Params::NONE)

              expect(issue.reload.iteration).to be_nil
            end
          end

          context 'setting to another iteration' do
            it 'calls NotificationService#changed_iteration_issue' do
              expect_next_instance_of(NotificationService::Async) do |ns|
                expect(ns).to receive(:changed_iteration_issue)
              end

              update_issue(iteration: iteration)
            end
          end
        end
      end

      context 'updating weight' do
        before_all { project.add_maintainer(author) }

        before do
          issue.update!(weight: 3)
        end

        context 'when weight is integer' do
          it 'updates to the exact value' do
            expect { update_issue(weight: 2) }.to change { issue.weight }.to(2)
          end
        end

        context 'when weight is float' do
          it 'rounds the value down' do
            expect { update_issue(weight: 1.8) }.to change { issue.weight }.to(1)
          end
        end

        context 'when weight is zero' do
          it 'sets the value to zero' do
            expect { update_issue(weight: 0) }.to change { issue.weight }.to(0)
          end
        end

        context 'when weight is a string' do
          it 'sets the value to 0' do
            expect { update_issue(weight: 'abc') }.to change { issue.weight }.to(0)
          end
        end
      end

      it_behaves_like 'updating issuable health status' do
        let(:issuable) { issue }
        let(:parent) { project }
      end

      context 'updating other fields' do
        it 'does not call UpdateDatesService' do
          expect(Epics::UpdateDatesService).not_to receive(:new)
          update_issue(title: 'foo')
        end
      end
    end

    context 'assigning iteration' do
      let_it_be(:cadence) { create(:iterations_cadence, group: group) }

      before_all { group.add_maintainer(author) }

      before do
        stub_licensed_features(iterations: true)
      end

      RSpec.shared_examples 'creates iteration resource event' do
        it 'creates a system note' do
          expect do
            update_issue(iteration: iteration)
          end.not_to change { Note.system.count }
        end

        it 'does not create a iteration change event' do
          expect do
            update_issue(iteration: iteration)
          end.to change { ResourceIterationEvent.count }.by(1)
        end
      end

      context 'group iterations' do
        let_it_be(:iteration) { create(:iteration, iterations_cadence: cadence) }

        it_behaves_like 'creates iteration resource event'
      end
    end

    context 'changing issue_type' do
      let_it_be(:sla_setting) { create(:project_incident_management_setting, :sla_enabled, project: project) }

      before do
        stub_licensed_features(incident_sla: true, quality_management: true)
      end

      context 'from issue to incident' do
        shared_examples 'creates an SLA' do
          it 'changes the issue to an incident with an SLA' do
            expect { update_issue(issue_type: 'incident') }.to change { IssuableSla.count }.by(1)
            expect(issue.reload.work_item_type).to be_incident
            expect(issue.issuable_sla).to be_present
          end
        end

        it_behaves_like 'creates an SLA'

        context 'system note fails to be created' do
          before do
            expect_next_instance_of(Note) do |note|
              expect(note).to receive(:valid?).and_return(false)
            end
          end

          it_behaves_like 'creates an SLA'
        end
      end

      context 'from incident to issue' do
        let!(:issue) { create(:incident, project: project) }
        let!(:sla) { create(:issuable_sla, issue: issue) }

        it 'does not remove the SLA or create a new one' do
          expect { update_issue(issue_type: 'issue') }.not_to change { IssuableSla.count }
          expect(issue.reload.issue_type).to eq('issue')
          expect(issue.reload.issuable_sla).to be_present
        end

        it 'destroys any pending escalations' do
          pending = create(:incident_management_pending_issue_escalation, issue: issue)
          pending_2 = create(:incident_management_pending_issue_escalation, issue: issue)

          update_issue(issue_type: 'issue')

          expect { pending.reload }.to raise_error(ActiveRecord::RecordNotFound)
          expect { pending_2.reload }.to raise_error(ActiveRecord::RecordNotFound)
        end
      end

      context 'from issue to restricted issue types' do
        context 'with permissions' do
          it 'changes the type' do
            expect { update_issue(issue_type: 'test_case') }
              .to change { issue.reload.issue_type }
              .from('issue')
              .to('test_case')
          end

          it 'does not create or remove an SLA' do
            expect { update_issue(issue_type: 'test_case') }.not_to change { IssuableSla.count }
            expect(issue.issuable_sla).to be_nil
          end
        end

        context 'without sufficient permissions' do
          let_it_be(:guest) { create(:user) }

          let(:user) { guest }

          before_all { project.add_guest(guest) }

          it 'excludes the issue type param' do
            expect { update_issue(issue_type: 'test_case') }.not_to change { issue.reload.issue_type }
          end
        end
      end
    end

    context 'assigning epic' do
      before do
        stub_licensed_features(epics: true)
      end

      let(:params) { { epic: epic } }

      subject { update_issue(params) }

      context 'when a user does not have permissions to assign an epic' do
        let(:user) { non_member }

        it 'raises an exception' do
          expect { subject }.to raise_error(Gitlab::Access::AccessDeniedError)
        end
      end

      context 'when a user has permissions to assign an epic' do
        before_all { group.add_guest(author) }

        context 'when ::WorkItems::LegacyEpics::EpicIssues::CreateService returns failure', :aggregate_failures do
          it 'does not send usage data for added or changed epic action' do
            link_sevice = double
            expect(::WorkItems::LegacyEpics::EpicIssues::CreateService).to receive(:new)
                                                   .with(epic, user,
                                                     { target_issuable: issue, skip_epic_dates_update: true, skip_add_children_limits: true, skip_work_item_update_limit: true })
                                                   .and_return(link_sevice)
            expect(link_sevice).to receive(:execute).and_return({ status: :failure })

            expect(Gitlab::UsageDataCounters::IssueActivityUniqueCounter).not_to receive(:track_issue_added_to_epic_action)

            subject
          end
        end

        context 'when the user is over the add children rate limit' do
          before do
            allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
            allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled?)
              .with(WorkItems::Callbacks::Hierarchy::ADD_CHILDREN_RATE_LIMIT_KEY, any_args).and_return(true)
          end

          it 'assigns the epic' do
            expect { update_issue(epic: epic) }.to change { issue.reload.epic }.from(nil).to(epic)
          end
        end

        context 'when issue does not belong to an epic yet' do
          it 'assigns an issue to the provided epic' do
            expect { update_issue(epic: epic) }.to change { issue.reload.epic }.from(nil).to(epic)
          end

          it 'calls ::WorkItems::LegacyEpics::EpicIssues::CreateService' do
            link_sevice = double
            expect(::WorkItems::LegacyEpics::EpicIssues::CreateService).to receive(:new)
              .with(epic, user, { target_issuable: issue, skip_epic_dates_update: true, skip_add_children_limits: true, skip_work_item_update_limit: true })
              .and_return(link_sevice)
            expect(link_sevice).to receive(:execute).and_return({ status: :success })

            subject
          end

          describe 'events tracking', :snowplow do
            it 'tracks usage data for added to epic action' do
              expect(Gitlab::UsageDataCounters::IssueActivityUniqueCounter).to receive(:track_issue_added_to_epic_action)
                                                                                 .with(author: user, project: project)

              subject
            end

            it_behaves_like 'internal event tracking' do
              let(:event) { Gitlab::UsageDataCounters::IssueActivityUniqueCounter::ISSUE_ADDED_TO_EPIC }
            end
          end

          it 'updates epic cache counts', :sidekiq_inline do
            expect { subject }.to change { epic.reload.total_opened_issue_count }.by(1)
          end
        end

        context 'when issue belongs to the epic already' do
          before do
            create(:epic_issue, epic: epic, issue: issue)
          end

          it 'does not error and keeps the same epic' do
            expect { subject }.not_to change { issue.reload.epic }
          end
        end

        context 'when issue belongs to another epic' do
          let_it_be(:epic2) { create(:epic, group: group) }

          before do
            create(:epic_issue, epic: epic2, issue: issue)
          end

          it 'assigns the issue passed to the provided epic' do
            expect { subject }.to change { issue.reload.epic }.from(epic2).to(epic)
          end

          it 'calls EpicIssues::CreateService' do
            link_sevice = double
            expect(::WorkItems::LegacyEpics::EpicIssues::CreateService).to receive(:new)
              .with(epic, user, { target_issuable: issue, skip_epic_dates_update: true, skip_add_children_limits: true, skip_work_item_update_limit: true })
              .and_return(link_sevice)
            expect(link_sevice).to receive(:execute).and_return({ status: :success })

            subject
          end

          describe 'events tracking', :snowplow do
            it 'tracks usage data for changed epic action' do
              expect(Gitlab::UsageDataCounters::IssueActivityUniqueCounter).to receive(:track_issue_changed_epic_action)
                                                                                 .with(author: user, project: project)

              subject
            end

            it_behaves_like 'internal event tracking' do
              let(:event) { Gitlab::UsageDataCounters::IssueActivityUniqueCounter::ISSUE_CHANGED_EPIC }
            end
          end

          it 'updates epic cache counts', :sidekiq_inline do
            expect { subject }.to change { epic.reload.total_opened_issue_count }.by(1)
              .and(change { epic2.reload.total_opened_issue_count }.by(-1))
          end
        end

        context 'when updating issue epic and milestone and assignee attributes' do
          let_it_be(:milestone) { create(:milestone, project: project) }
          let_it_be(:assignee_user1) { create(:user) }

          let(:params) { { epic: epic, milestone_id: milestone.id, assignee_ids: [assignee_user1.id] } }

          before_all { project.add_guest(assignee_user1) }

          it 'assigns the issue passed to the provided epic', :sidekiq_inline do
            expect do
              subject
              issue.reload
            end.to change { issue.epic }.from(nil).to(epic)
                   .and(change { issue.assignees }.from([]).to([assignee_user1]))
                   .and(change { issue.milestone }.from(nil).to(milestone))
                   .and(change { ResourceMilestoneEvent.count }.by(1))
                   .and(change { Note.count }.by(3))
          end

          context 'when milestone and epic attributes are changed from description' do
            let(:params) { { description: %(/epic #{epic.to_reference}\n/milestone #{milestone.to_reference}\n/assign #{assignee_user1.to_reference}) } }

            it 'assigns the issue passed to the provided epic', :sidekiq_inline do
              expect do
                subject
                issue.reload
              end.to change { issue.epic }.from(nil).to(epic)
                     .and(change { issue.assignees }.from([]).to([assignee_user1]))
                     .and(change { issue.milestone }.from(nil).to(milestone))
                     .and(change { ResourceMilestoneEvent.count }.by(1))
                     .and(change { Note.count }.by(4))
            end
          end

          context 'when assigning epic raises an exception' do
            let(:mock_service) { double('service', execute: { status: :error, message: 'failed to assign epic' }) }

            it 'assigns the issue passed to the provided epic' do
              expect(::WorkItems::LegacyEpics::EpicIssues::CreateService).to receive(:new).and_return(mock_service)

              expect { subject }.to raise_error(EE::Issues::BaseService::EpicAssignmentError, 'failed to assign epic')
            end
          end
        end
      end
    end

    context 'removing epic' do
      before do
        stub_licensed_features(epics: true)
      end

      subject { update_issue(epic: nil) }

      context 'when a user has permissions to assign an epic' do
        before_all { group.add_maintainer(author) }

        context 'when issue does not belong to an epic yet' do
          it 'does not do anything' do
            expect { subject }.not_to change { issue.reload.epic }
          end

          describe 'events tracking', :snowplow do
            it 'does not send usage data for removed epic action' do
              expect(Gitlab::UsageDataCounters::IssueActivityUniqueCounter).not_to receive(:track_issue_removed_from_epic_action)

              subject
            end

            it 'does not send a Snowplow event' do
              subject

              expect_no_snowplow_event
            end
          end
        end

        context 'when issue belongs to an epic' do
          before do
            create(:epic_issue, epic: epic, issue: issue)
          end

          it 'unassigns the epic' do
            expect { subject }.to change { issue.reload.epic }.from(epic).to(nil)
          end

          it 'calls WorkItems::LegacyEpics::EpicIssues::DestroyService' do
            link_sevice = double
            expect(::WorkItems::LegacyEpics::EpicIssues::DestroyService).to receive(:new).with(EpicIssue.last, user).and_return(link_sevice)
            expect(link_sevice).to receive(:execute).and_return({ status: :success })

            subject
          end

          describe 'events tracking', :snowplow do
            it 'tracks usage data for removed from epic action' do
              expect(Gitlab::UsageDataCounters::IssueActivityUniqueCounter).to receive(:track_issue_removed_from_epic_action)
                                                                                 .with(author: user, project: project)

              subject
            end

            it_behaves_like 'internal event tracking' do
              let(:event) { Gitlab::UsageDataCounters::IssueActivityUniqueCounter::ISSUE_REMOVED_FROM_EPIC }
            end
          end

          context 'but EpicIssues::DestroyService returns failure', :aggregate_failures do
            it 'does not send usage data for removed epic action' do
              link_sevice = double
              expect(::WorkItems::LegacyEpics::EpicIssues::DestroyService).to receive(:new).with(EpicIssue.last, user).and_return(link_sevice)
              expect(link_sevice).to receive(:execute).and_return({ status: :failure })
              expect(Gitlab::UsageDataCounters::IssueActivityUniqueCounter).not_to receive(:track_issue_removed_from_epic_action)

              subject
            end
          end
        end
      end
    end

    context 'updating escalation status' do
      let(:opts) { { escalation_status: { policy: policy } } }
      let(:escalation_update_class) { ::IncidentManagement::IssuableEscalationStatuses::AfterUpdateService }

      let!(:policy) { create(:incident_management_escalation_policy, project: project) }

      before_all { group.add_developer(author) }

      before do
        stub_licensed_features(oncall_schedules: true, escalation_policies: true)
      end

      # Requires `expected_policy` and `expected_status` to be defined
      shared_examples 'updates the escalation status record' do
        let(:service_double) { instance_double(escalation_update_class) }

        it 'has correct values' do
          update_issue(opts)

          expect(issue.escalation_status.policy).to eq(expected_policy)
          expect(issue.escalation_status.status_name).to eq(expected_status)
        end

        it 'triggers side-effects' do
          expected_full_payload = include(
            expected_payload.merge(
              event_type: 'issue',
              object_kind: 'issue'
            )
          )
          expect(escalation_update_class).to receive(:new).with(issue, user).and_return(service_double)
          expect(service_double).to receive(:execute)

          delegated_project = project.project_namespace.project

          expect(delegated_project).to receive(:execute_hooks).with(expected_full_payload, :issue_hooks)
          expect(delegated_project).to receive(:execute_integrations).with(expected_full_payload, :issue_hooks)

          # For incident specific actions
          expected_full_payload = include(
            expected_payload.merge(
              event_type: 'incident',
              object_kind: 'incident'
            )
          )
          expect(delegated_project).to receive(:execute_integrations).with(expected_full_payload, :incident_hooks)

          update_issue(opts)
        end
      end

      shared_examples 'does not change the status record' do
        specify do
          expect { update_issue(opts) }.not_to change { issue.reload.escalation_status }
        end

        it 'does not trigger side-effects' do
          expect(project).not_to receive(:execute_hooks)
          expect(project).not_to receive(:execute_integrations)

          update_issue(opts)
        end
      end

      context 'with an existing escalation status record' do
        let!(:escalation_status) { create(:incident_management_issuable_escalation_status, issue: issue) }

        context 'when issue is an incident' do
          let(:issue) { create(:incident, :unchanged, project: project) }

          context 'setting the escalation policy' do
            include_examples 'updates the escalation status record' do
              let(:expected_policy) { policy }
              let(:expected_status) { :triggered }

              let(:expected_payload) do
                {
                  changes: {
                    escalation_policy: { current: { id: expected_policy.id, name: expected_policy.name }, previous: nil }
                  },
                  object_attributes: include(
                    escalation_policy: { id: expected_policy.id, name: expected_policy.name },
                    escalation_status: expected_status,
                    action: 'update'
                  )
                }
              end
            end

            context 'with the policy value defined but unchanged' do
              let!(:escalation_status) { create(:incident_management_issuable_escalation_status, :paging, issue: issue, policy: policy) }

              it_behaves_like 'does not change the status record'
            end
          end

          context 'unsetting the escalation policy' do
            let(:policy) { nil }

            context 'when the policy is already set' do
              let!(:escalation_status) { create(:incident_management_issuable_escalation_status, :paging, issue: issue) }
              let(:expected_policy) { nil }

              include_examples 'updates the escalation status record' do
                let(:expected_policy) { nil }
                let(:expected_status) { :triggered }

                let(:expected_payload) do
                  {
                    changes: {
                      escalation_policy: {
                        current: expected_policy,
                        previous: { id: escalation_status.policy.id, name: escalation_status.policy.name }
                      }
                    },
                    object_attributes: include(
                      escalation_policy: expected_policy,
                      escalation_status: expected_status,
                      action: 'update'
                    )
                  }
                end
              end

              context 'in addition to other attributes' do
                let(:opts) { { escalation_status: { policy: policy, status: 'acknowledged' } } }

                include_examples 'updates the escalation status record' do
                  let(:expected_policy) { nil }
                  let(:expected_status) { :acknowledged }

                  let(:expected_payload) do
                    {
                      changes: {
                        escalation_policy: {
                          current: expected_policy,
                          previous: { id: escalation_status.policy.id, name: escalation_status.policy.name }
                        },
                        escalation_status: { current: expected_status, previous: :triggered }
                      },
                      object_attributes: include(
                        escalation_policy: expected_policy,
                        escalation_status: expected_status,
                        action: 'update'
                      )
                    }
                  end
                end
              end
            end

            context 'with the policy value defined but unchanged' do
              it_behaves_like 'does not change the status record'
            end
          end
        end

        context 'when issue is not an incident' do
          it_behaves_like 'does not change the status record'
        end
      end

      context 'without an existing escalation status record' do
        let(:issue) { create(:incident, :unchanged, project: project) }

        include_examples 'updates the escalation status record' do
          let(:expected_policy) { policy }
          let(:expected_status) { :triggered }

          let(:expected_payload) do
            {
              changes: {
                escalation_policy: {
                  current: { id: expected_policy.id, name: expected_policy.name },
                  previous: nil
                }
              },
              object_attributes: include(
                escalation_policy: { id: expected_policy.id, name: expected_policy.name },
                escalation_status: expected_status,
                action: 'update'
              )
            }
          end
        end
      end
    end

    it_behaves_like 'existing issuable with scoped labels' do
      let(:issuable) { issue }
      let(:parent) { project }
    end

    it_behaves_like 'issue with epic_id parameter' do
      let(:execute) { described_class.new(container: project, current_user: user, params: params).execute(issue) }
      let(:returned_issue) { execute }
    end

    context 'when epic_id is nil' do
      before_all { group.add_maintainer(author) }

      before do
        stub_licensed_features(epics: true)
        create(:epic_issue, epic: epic, issue: issue)
      end

      let(:epic_issue) { issue.epic_issue }
      let(:params) { { epic_id: nil } }

      subject { update_issue(params) }

      it 'removes epic issue link' do
        expect { subject }.to change { issue.reload.epic }.from(epic).to(nil)
      end

      it 'calls EpicIssues::DestroyService' do
        link_sevice = double
        expect(::WorkItems::LegacyEpics::EpicIssues::DestroyService).to receive(:new).with(epic_issue, user).and_return(link_sevice)
        expect(link_sevice).to receive(:execute).and_return({ status: :success })

        subject
      end
    end

    context 'promoting to epic' do
      before_all { group.add_developer(author) }

      before do
        stub_licensed_features(epics: true)
      end

      context 'when promote_to_epic param is present' do
        it 'promotes issue to epic' do
          expect { update_issue(promote_to_epic: true) }.to change { Epic.count }.by(1)
          expect(issue.reload.promoted_to_epic_id).to be_present
        end

        context 'when the user is over the work item update limit' do
          before do
            allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
            allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled?)
              .with(:work_item_update, scope: { user: user }, users_allowlist: []).and_return(true)
          end

          it 'does not promote the issue' do
            expect(::WorkItems::LegacyEpics::IssuePromoteService).not_to receive(:new)

            expect { update_issue(promote_to_epic: true) }.to raise_error(RateLimitedService::RateLimitedError)
            expect(issue.reload.promoted_to_epic_id).to be_nil
          end
        end
      end

      context 'when promote_to_epic param is not present' do
        it 'does not promote issue to epic' do
          expect { update_issue(promote_to_epic: false) }.not_to change { Epic.count }
          expect(issue.reload.promoted_to_epic_id).to be_nil
        end
      end

      context 'when the promotion fails' do
        before do
          allow_next_instance_of(::WorkItems::LegacyEpics::IssuePromoteService) do |service|
            allow(service).to receive(:execute)
              .and_raise(::WorkItems::LegacyEpics::IssuePromoteService::PromoteError, 'Promotion failed.')
          end
        end

        it 'returns the error and applies the other changes' do
          result = update_issue(promote_to_epic: true, title: 'New title')

          expect(result.errors[:base]).to contain_exactly('Promotion failed.')
          expect(issue.reload.title).to eq('New title')
          expect(issue.promoted_to_epic_id).to be_nil
        end

        context 'when combined with a move' do
          let_it_be(:target_project) { create(:project, developers: [author]) }

          it 'reports the promotion error on the moved issue' do
            result = nil

            expect { result = update_issue(promote_to_epic: true, target_container: target_project) }
              .to change { target_project.issues.count }.by(1)

            expect(result.project).to eq(target_project)
            expect(result.errors.full_messages).to contain_exactly('Promotion failed.')
            expect(issue.reload.promoted_to_epic_id).to be_nil
          end
        end
      end
    end

    context 'when source and destination validation errors overlap for a work item' do
      let_it_be(:target_project) { create(:project, developers: author) }

      before_all do
        project.add_developer(author)
      end

      it 'returns the validation error once without moving the issue', :aggregate_failures do
        work_item = WorkItem.find(issue.id)
        original_title = work_item.title
        expected_error = work_item.errors.full_message(:title, work_item.errors.generate_message(:title, :blank))

        result = described_class.new(
          container: project, current_user: author, params: { title: '', target_container: target_project }
        ).execute(work_item)

        expect(result.errors.full_messages).to contain_exactly(expected_error)
        expect(issue.reload).to have_attributes(title: original_title, state: 'opened', moved_to_id: nil)
        expect(target_project.work_items).to be_empty
      end
    end

    describe 'publish to status page' do
      let(:execute) { update_issue(params) }
      let(:issue_id) { execute&.id }

      before do
        create(:status_page_published_incident, issue: issue)
      end

      context 'when update succeeds' do
        let(:params) { { title: 'New title' } }

        include_examples 'trigger status page publish'
      end

      context 'when closing' do
        let(:params) { { state_event: 'close' } }

        include_examples 'trigger status page publish'
      end

      context 'when reopening' do
        let(:issue) { create(:issue, :closed, project: project) }
        let(:params) { { state_event: 'reopen' } }

        include_examples 'trigger status page publish'
      end

      context 'when update fails' do
        let(:params) { { title: nil } }

        include_examples 'no trigger status page publish'

        it 'retains the validation error' do
          result = update_issue(params)

          expect(result.errors[:title]).not_to be_empty
        end
      end

      context 'when a move fails after saving a title edit' do
        include_context 'status page enabled'

        it 'publishes the edit and keeps the move error', :aggregate_failures do
          validation_message = format(
            _('cannot be changed to %{new_type} with these child item types.'), new_type: 'Task'
          )
          project.add_maintainer(user)
          target_project = create(:project, maintainers: user)
          task_child = create(:work_item, :task, project: project)
          create(:parent_link, work_item_parent: WorkItem.find(issue.id), work_item: task_child)
          allow(StatusPage::PublishWorker).to receive(:perform_async)

          result = update_issue(
            title: 'New title', target_container: target_project,
            target_work_item_type_id: build(:work_item_system_defined_type, :task).id
          )

          expect(StatusPage::PublishWorker).to have_received(:perform_async).with(user.id, project.id, issue.id)
          expect(result.errors.full_messages).to contain_exactly(
            "#{WorkItem.human_attribute_name(:work_item_type_id)} #{validation_message}"
          )
          expect(issue.reload).to have_attributes(title: 'New title', state: 'opened', moved_to_id: nil)
        end
      end

      context 'when model validation and a move both fail' do
        let_it_be(:target_project) { create(:project, maintainers: author) }
        let(:task_child) { create(:work_item, :task, project: project) }
        let(:params) do
          {
            title: nil, target_container: target_project,
            target_work_item_type_id: build(:work_item_system_defined_type, :task).id
          }
        end

        before_all do
          project.add_maintainer(author)
        end

        before do
          create(:parent_link, work_item_parent: WorkItem.find(issue.id), work_item: task_child)
        end

        include_examples 'no trigger status page publish'

        it 'returns each error once' do
          validation_message = format(
            _('cannot be changed to %{new_type} with these child item types.'), new_type: 'Task'
          )

          expect(update_issue(params).errors.full_messages).to contain_exactly(
            issue.errors.full_message(:title, issue.errors.generate_message(:title, :blank)),
            "#{WorkItem.human_attribute_name(:work_item_type_id)} #{validation_message}"
          )
        end
      end
    end

    context 'when issue is of requirement type' do
      let(:requirement) { create(:work_item, :requirement, project: project).requirement }
      let(:issue) { requirement.requirement_issue }

      before do
        stub_licensed_features(requirements: true)
      end

      context 'when updating last test report state' do
        context 'as passing' do
          it 'creates passing test report with null build_id' do
            expect { update_issue(last_test_report_state: 'passed') }.to change { RequirementsManagement::TestReport.count }.from(0).to(1)
            test_report = requirement.test_reports.last
            expect(requirement.last_test_report_state).to eq('passed')
            expect(requirement.last_test_report_manually_created?).to be(true)
            expect(test_report.state).to eq('passed')
            expect(test_report.build).to be_nil
            expect(test_report.author).to eq(user)
          end
        end

        context 'as failed' do
          it 'creates failing test report with null build_id' do
            expect { update_issue(last_test_report_state: 'failed') }.to change { RequirementsManagement::TestReport.count }.from(0).to(1)
            test_report = requirement.test_reports.last
            expect(requirement.last_test_report_state).to eq('failed')
            expect(requirement.last_test_report_manually_created?).to be(true)
            expect(test_report.state).to eq('failed')
            expect(test_report.build).to be_nil
            expect(test_report.author).to eq(user)
          end
        end

        context 'when user cannot create test reports' do
          it 'does not create test report' do
            allow(Ability).to receive(:allowed?).and_call_original
            allow(Ability).to receive(:allowed?).with(user, :create_requirement_test_report, project).and_return(false)

            expect { update_issue(last_test_report_state: 'failed') }.not_to change { RequirementsManagement::TestReport.count }
          end
        end

        context 'when something goes wrong' do
          it 'does not create a test report nor update issue' do
            allow(issue).to receive(:valid?).and_return(false)

            expect { update_issue(title: 'test', last_test_report_state: 'failed') }
              .to not_change { RequirementsManagement::TestReport.count }
              .and not_change { issue.reload }
          end
        end
      end
    end

    context 'with Amazon Q disabled' do
      before_all { project.add_developer(author) }

      context '/q dev' do
        it 'does not trigger the Amazon Q service' do
          expect(::Ai::AmazonQ::AmazonQTriggerService).not_to receive(:new)

          update_issue(description: "/q dev")
        end
      end
    end

    context 'with Amazon Q enabled' do
      before_all { project.add_developer(author) }

      before do
        allow(::Ai::AmazonQ).to receive(:enabled?).and_return(true)
      end

      context '/q dev' do
        let(:trigger_service) { instance_double(::Ai::AmazonQ::AmazonQTriggerService) }

        it 'triggers the Amazon Q service' do
          expect(trigger_service).to receive(:execute)
          expect(::Ai::AmazonQ::AmazonQTriggerService).to receive(:new).with(
            user: user,
            command: 'dev',
            source: an_instance_of(Issue)
          ).and_return(trigger_service)

          update_issue(description: "/q")
        end
      end
    end

    context 'clone a group level Epic work item' do
      let_it_be(:work_item_epic, freeze: false) { create(:work_item, :epic_with_legacy_epic, :group_level, namespace: group) }
      let_it_be(:sub_group) { create(:group, parent: group) }
      let_it_be(:clone_service_class, freeze: false) { ::WorkItems::DataSync::CloneService }

      before_all do
        group.add_owner(author)
        sub_group.add_owner(author)
      end

      before do
        stub_licensed_features(epics: true)
      end

      shared_examples 'does not call the clone service' do
        it 'does not instantiate the clone service' do
          expect(::WorkItems::DataSync::CloneService).not_to receive(:new)

          described_class.new(
            container: group,
            current_user: user,
            params: { target_clone_container: sub_group, clone_with_notes: true }
          ).execute(work_item_epic)
        end
      end

      it 'calls the clone service with the proper issue and group' do
        expect_next_instance_of(clone_service_class) do |service|
          expect(service).to receive(:execute).and_call_original
        end

        new_issue = described_class.new(container: group, current_user: user, params: { target_clone_container: sub_group }).execute(work_item_epic)

        expect(new_issue.namespace).to eq(sub_group)
        expect(new_issue.title).to eq(work_item_epic.title)
      end

      context 'when licensed feature epics is not available' do
        before do
          stub_licensed_features(epics: false)
        end

        it_behaves_like 'does not call the clone service'
      end

      context 'clone an epic with notes' do
        it 'calls the move service with the proper issue and group' do
          expect_next_instance_of(clone_service_class) do |service|
            expect(service).to receive(:execute).and_call_original
          end

          new_issue = described_class.new(container: group, current_user: user, params: { target_clone_container: sub_group, clone_with_notes: true }).execute(work_item_epic)

          expect(new_issue.namespace).to eq(sub_group)
          expect(new_issue.title).to eq(work_item_epic.title)
          expect(new_issue.notes.count).to eq(work_item_epic.notes.count)
        end
      end
    end

    context 'move a group level Epic work item' do
      let_it_be(:work_item_epic, freeze: false) { create(:work_item, :epic_with_legacy_epic, :group_level, namespace: group) }
      let_it_be(:sub_group) { create(:group, parent: group) }
      let_it_be(:move_service_class, freeze: false) { ::WorkItems::DataSync::MoveService }

      before_all do
        group.add_owner(author)
        sub_group.add_owner(author)
      end

      before do
        stub_licensed_features(epics: true)
      end

      shared_examples 'does not call the move service' do
        it 'does not instantiate the move service' do
          expect(::WorkItems::DataSync::MoveService).not_to receive(:new)

          described_class.new(
            container: group,
            current_user: user,
            params: { target_container: sub_group }
          ).execute(work_item_epic)
        end
      end

      it 'calls the move service with the proper issue and group' do
        expect_next_instance_of(move_service_class) do |service|
          expect(service).to receive(:execute).and_call_original
        end

        new_issue = described_class.new(container: group, current_user: user, params: { target_container: sub_group }).execute(work_item_epic)

        expect(new_issue.namespace).to eq(sub_group)
        expect(new_issue.title).to eq(work_item_epic.title)
      end

      context "when licensed feature epics is not available" do
        before do
          stub_licensed_features(epics: false)
        end

        it_behaves_like 'does not call the move service'
      end
    end

    context 'AI flow triggers on assignment' do
      let_it_be(:service_account_1) { create(:service_account, username: 'flow-trigger-1') }
      let_it_be(:service_account_2) { create(:service_account, username: 'flow-trigger-2') }
      let_it_be(:service_account_3) { create(:service_account, username: 'flow-trigger-3') }
      let_it_be(:regular_user) { create(:user) }
      let_it_be(:flow_trigger_1) { create(:ai_flow_trigger, project: project, event_types: [1], user: service_account_1) }
      let_it_be(:flow_trigger_2) { create(:ai_flow_trigger, project: project, event_types: [1], user: service_account_2) }
      let_it_be(:flow_trigger_3) { create(:ai_flow_trigger, project: project, event_types: [0], user: service_account_3) }

      let(:run_service_1) { instance_double(::Ai::FlowTriggers::RunService) }
      let(:run_service_2) { instance_double(::Ai::FlowTriggers::RunService) }

      before_all do
        project.add_developer(author)
        project.add_developer(service_account_1)
        project.add_developer(service_account_2)
        project.add_developer(service_account_3)
        project.add_developer(regular_user)
      end

      before do
        allow(::Gitlab::Llm::StageCheck).to receive(:available?).with(project, :duo_workflow).and_return(true)
        stub_ee_application_setting(duo_features_enabled: true)
        allow(user).to receive(:allowed_to_use?).with(:duo_agent_platform, anything).and_return(true)
      end

      context 'when assigning multiple users with flow triggers' do
        it 'triggers all matching flow trigger services' do
          expect(run_service_1).to receive(:execute).with(
            { input: issue.iid.to_s, event: :assign, triggered_by_username: user.username }
          )
          expect(run_service_2).to receive(:execute).with(
            { input: issue.iid.to_s, event: :assign, triggered_by_username: user.username }
          )

          expect(::Ai::FlowTriggers::RunService).to receive(:new)
            .with(project: project, current_user: user, resource: issue, flow_trigger: flow_trigger_1, parent_workflow: nil)
            .and_return(run_service_1)
          expect(::Ai::FlowTriggers::RunService).to receive(:new)
            .with(project: project, current_user: user, resource: issue, flow_trigger: flow_trigger_2, parent_workflow: nil)
            .and_return(run_service_2)

          update_issue(assignee_ids: [service_account_1.id, service_account_2.id])
        end
      end

      context 'when assigning users with mixed trigger types' do
        it 'only triggers assign event flow triggers' do
          expect(run_service_1).to receive(:execute).with(
            { input: issue.iid.to_s, event: :assign, triggered_by_username: user.username }
          )
          expect(::Ai::FlowTriggers::RunService).to receive(:new)
            .with(project: project, current_user: user, resource: issue, flow_trigger: flow_trigger_1, parent_workflow: nil)
            .and_return(run_service_1)

          expect(::Ai::FlowTriggers::RunService).not_to receive(:new)
            .with(project: project, current_user: user, resource: issue, flow_trigger: flow_trigger_3)

          update_issue(assignee_ids: [service_account_1.id, service_account_3.id])
        end
      end

      context 'when assigning users without flow triggers' do
        it 'does not trigger any flow trigger services' do
          expect(::Ai::FlowTriggers::RunService).not_to receive(:new)

          update_issue(assignee_ids: [regular_user.id])
        end
      end

      context 'when assigning a service account with a trigger inherited from the top-level group' do
        let_it_be(:inheritance_consumer) { create(:ai_catalog_item_consumer, :inheritance, group: group) }
        let_it_be(:inherited_trigger) do
          create(:ai_flow_trigger, :for_inheritance_consumer, group: group,
            ai_catalog_item_consumer: inheritance_consumer, event_types: [::Ai::FlowTrigger::EVENT_TYPES[:assign]])
        end

        before_all do
          project.add_developer(inheritance_consumer.service_account)
        end

        it 'triggers the inherited flow trigger' do
          expect(run_service_1).to receive(:execute).with(
            { input: issue.iid.to_s, event: :assign, triggered_by_username: user.username }
          )
          expect(::Ai::FlowTriggers::RunService).to receive(:new)
            .with(project: project, current_user: user, resource: issue, flow_trigger: inherited_trigger,
              parent_workflow: nil)
            .and_return(run_service_1)

          update_issue(assignee_ids: [inheritance_consumer.service_account.id])
        end

        context 'when the ai_catalog_group_inherited_consumers feature flag is disabled' do
          before do
            stub_feature_flags(ai_catalog_group_inherited_consumers: false)
          end

          it 'does not trigger any flow trigger services' do
            expect(::Ai::FlowTriggers::RunService).not_to receive(:new)

            update_issue(assignee_ids: [inheritance_consumer.service_account.id])
          end
        end
      end

      context 'when the matching flow trigger is inactive' do
        before do
          ::Ai::FlowTrigger.find(flow_trigger_1.id).update!(active: false)
        end

        it 'does not trigger any flow trigger services' do
          expect(::Ai::FlowTriggers::RunService).not_to receive(:new)

          update_issue(assignee_ids: [service_account_1.id])
        end
      end

      context 'when no new assignees are added' do
        before do
          issue.update!(assignee_ids: [service_account_1.id])
        end

        it 'does not trigger any flow trigger services' do
          expect(::Ai::FlowTriggers::RunService).not_to receive(:new)

          update_issue(assignee_ids: [service_account_1.id])
        end
      end

      context 'when user cannot trigger AI flow' do
        before do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(user, :trigger_ai_flow, project).and_return(false)
        end

        it 'does not trigger any flow trigger services' do
          expect(::Ai::FlowTriggers::RunService).not_to receive(:new)

          update_issue(assignee_ids: [service_account_1.id, service_account_2.id])
        end
      end
    end
  end
end
