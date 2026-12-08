# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::UpdateService, '#execute', :clean_gitlab_redis_rate_limiting,
  feature_category: :groups_and_projects do
  let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- specs mutate instance AI settings stored on the default organization

  let!(:user) { create(:user) }
  let!(:group) { create(:group, :public).reload } # reload clears previous_changes on the group settings from the create

  context 'audit events' do
    let(:audit_event_params) do
      {
        author_id: user.id,
        entity_id: group.id,
        entity_type: 'Group',
        details: {
          author_name: user.name,
          author_class: user.class.name,
          target_id: group.id,
          target_type: 'Group',
          target_details: group.full_path
        }
      }
    end

    before do
      group.add_owner(user)
    end

    describe '#visibility' do
      include_examples 'audit event logging' do
        let(:fail_condition!) do
          allow(group).to receive(:save).and_return(false)
        end

        let(:operation_params) { { visibility_level: Gitlab::VisibilityLevel::PRIVATE } }

        let(:attributes) do
          audit_event_params.tap do |param|
            param[:details].merge!(
              change: 'visibility',
              from: 'Public',
              to: 'Private',
              custom_message: "Changed visibility from Public to Private",
              event_name: 'group_visibility_level_updated'
            )
          end
        end
      end
    end

    describe 'ip restrictions' do
      context 'when IP restrictions were changed' do
        include_examples 'audit event logging' do
          let(:fail_condition!) do
            allow(group).to receive(:save).and_return(false)
          end

          let(:operation_params) { { ip_restriction_ranges: '192.168.0.0/24,10.0.0.0/8' } }

          let(:attributes) do
            audit_event_params.tap do |param|
              param[:details].merge!(
                event_name: 'ip_restrictions_changed',
                custom_message: "Group IP restrictions updated from '' to '192.168.0.0/24,10.0.0.0/8'"
              )
            end
          end
        end
      end
    end

    describe 'allowed email domain' do
      context 'when allowed email domains were changed' do
        include_examples 'audit event logging' do
          let(:fail_condition!) do
            allow(group).to receive(:save).and_return(false)
          end

          let(:operation_params) { { allowed_email_domains_list: 'abcd.com,test.com' } }

          let(:attributes) do
            audit_event_params.tap do |param|
              param[:details].merge!(
                event_name: 'allowed_email_domain_updated',
                custom_message: "Allowed email domain names updated from '' to 'abcd.com,test.com'"
              )
            end
          end
        end
      end
    end

    def operation(update_params = operation_params)
      update_group(group, user, **update_params)
    end
  end

  context 'sub group' do
    let(:parent_group) { create :group }
    let(:group) { create(:group, parent: parent_group).reload } # reload clears previous_changes on the group settings

    subject { update_group(group, user, { name: 'new_sub_group_name' }) }

    before do
      parent_group.add_owner(user)
    end

    include_examples 'sends streaming audit event'
  end

  describe 'changing file_template_project_id' do
    let(:group) { create(:group) }
    let(:valid_project) { create(:project, namespace: group) }
    let(:user) { create(:user) }

    def update_file_template_project_id(id)
      update_group(group, user, file_template_project_id: id)
    end

    before do
      stub_licensed_features(custom_file_templates_for_namespace: true)
    end

    context 'as a group maintainer' do
      before do
        group.add_maintainer(user)
      end

      it 'does not allow a project to be removed' do
        create(:namespace_template_setting, namespace: group, file_template_project_id: valid_project.id)
        group.reset

        expect(update_file_template_project_id(nil)).to be_falsy
        expect(group.errors[:file_template_project_id]).to include('cannot be changed by you')
      end

      it 'does not allow a project to be set' do
        expect(update_file_template_project_id(valid_project.id)).to be_falsy
        expect(group.errors[:file_template_project_id]).to include('cannot be changed by you')
      end
    end

    context 'as a group owner' do
      before do
        group.add_owner(user)
      end

      it 'allows a project to be removed' do
        create(:namespace_template_setting, namespace: group, file_template_project_id: valid_project.id)
        group.reset

        expect(update_file_template_project_id(nil)).to be_truthy
        expect(group.reload.namespace_template_setting.file_template_project_id).to be_nil
      end

      it 'allows a valid project to be set' do
        expect(update_file_template_project_id(valid_project.id)).to be_truthy
        expect(group.reload.namespace_template_setting.file_template_project_id).to eq(valid_project.id)
      end

      it 'creates the namespace_template_setting record when missing' do
        expect(group.namespace_template_setting).to be_nil

        expect { update_file_template_project_id(valid_project.id) }
          .to change { Namespaces::TemplateSetting.where(namespace: group).count }.by(1)
      end

      it 'does not allow a project outwith the group to be set' do
        invalid_project = create(:project)

        expect(update_file_template_project_id(invalid_project.id)).to be_falsy
        expect(group.errors[:file_template_project_id]).to include('is invalid')
      end

      it 'does not allow a non-existent project to be set' do
        invalid_project = create(:project)
        invalid_project.destroy!

        expect(update_file_template_project_id(invalid_project.id)).to be_falsy
        expect(group.errors[:file_template_project_id]).to include('is invalid')
      end

      context 'in a subgroup' do
        let(:parent_group) { create(:group) }
        let(:hidden_project) { create(:project, :private, namespace: parent_group) }
        let(:group) { create(:group, parent: parent_group) }

        before do
          group.update!(parent: parent_group)
        end

        it 'does not allow a project the group owner cannot see to be set' do
          expect(update_file_template_project_id(hidden_project.id)).to be_falsy
          expect(group.reload.namespace_template_setting).to be_nil
        end

        it 'allows a project in the subgroup to be set' do
          expect(update_file_template_project_id(valid_project.id)).to be_truthy
          expect(group.reload.namespace_template_setting.file_template_project_id).to eq(valid_project.id)
        end
      end
    end
  end

  describe 'changing custom_project_templates_group_id' do
    let(:user) { create(:user) }
    let(:group) { create(:group) }
    let(:subgroup) { create(:group, parent: group) }

    def update_custom_project_templates_group_id(id)
      update_group(group, user, custom_project_templates_group_id: id)
    end

    before do
      stub_licensed_features(group_project_templates: true)
      group.add_owner(user)
    end

    it 'sets the value on namespace_template_setting' do
      expect(update_custom_project_templates_group_id(subgroup.id)).to be_truthy
      expect(group.reload.namespace_template_setting.custom_project_templates_group_id).to eq(subgroup.id)
    end

    it 'creates the namespace_template_setting record when missing' do
      expect(group.namespace_template_setting).to be_nil

      expect { update_custom_project_templates_group_id(subgroup.id) }
        .to change { Namespaces::TemplateSetting.where(namespace: group).count }.by(1)
    end

    it 'does not create a namespace_template_setting record for blank values' do
      expect(group.namespace_template_setting).to be_nil

      expect { update_group(group, user, file_template_project_id: '', custom_project_templates_group_id: nil) }
        .not_to change { Namespaces::TemplateSetting.where(namespace: group).count }
    end

    it 'clears the value' do
      create(:namespace_template_setting, namespace: group, custom_project_templates_group_id: subgroup.id)
      group.reset

      expect(update_custom_project_templates_group_id(nil)).to be_truthy
      expect(group.reload.namespace_template_setting.custom_project_templates_group_id).to be_nil
    end

    it 'rejects a group that is not a subgroup' do
      expect(update_custom_project_templates_group_id(create(:group).id)).to be_falsy
      expect(group.errors[:'namespace_template_setting.custom_project_templates_group_id'])
        .to include('has to be a subgroup of the group')
    end
  end

  context 'repository_size_limit assignment as Bytes' do
    let_it_be(:group, freeze: false) { create(:group, repository_size_limit: 0) }
    let_it_be(:admin_user) { create(:admin) }

    context 'when the user is an admin and admin mode is enabled', :enable_admin_mode do
      context 'when the param is present' do
        let(:opts) { { repository_size_limit: '100' } }

        it 'converts from MiB to Bytes' do
          update_group(group, admin_user, opts)

          expect(group.reload.repository_size_limit).to eql(100 * 1024 * 1024)
        end
      end

      context 'when the param is an empty string' do
        let(:opts) { { repository_size_limit: '' } }

        it 'assigns a nil value' do
          update_group(group, admin_user, opts)

          expect(group.reload.repository_size_limit).to be_nil
        end
      end
    end

    context 'when the user is an admin and admin mode is disabled' do
      let(:opts) { { repository_size_limit: '100' } }

      it 'does not update the limit' do
        update_group(group, admin_user, opts)

        expect(group.reload.repository_size_limit).to eq(0)
      end
    end

    context 'when the user is not an admin' do
      let(:opts) { { repository_size_limit: '100' } }

      it 'does not persist the limit' do
        update_group(group, user, opts)

        expect(group.reload.repository_size_limit).to eq(0)
      end
    end
  end

  context 'setting ip_restriction' do
    let(:group) { create(:group) }

    subject { update_group(group, user, params) }

    before do
      stub_licensed_features(group_ip_restriction: true)
    end

    context 'when ip_restriction already exists' do
      let!(:ip_restriction) { IpRestriction.create!(group: group, range: '10.0.0.0/8') }

      context 'empty ip restriction param' do
        let(:params) { { ip_restriction_ranges: '' } }

        it 'deletes ip restriction' do
          expect(group.ip_restrictions.first.range).to eql('10.0.0.0/8')

          subject

          expect(group.reload.ip_restrictions.count).to eq(0)
        end
      end
    end
  end

  context 'setting allowed email domain' do
    let(:group) { create(:group, :private) }
    let(:user) { create(:user, email: 'admin@gitlab.com') }

    subject { update_group(group, user, params) }

    before do
      stub_licensed_features(group_allowed_email_domains: true)
    end

    context 'when allowed_email_domain already exists' do
      let!(:allowed_domain) { create(:allowed_email_domain, group: group, domain: 'gitlab.com') }

      context 'allowed_email_domains_list param is not specified' do
        let(:params) { {} }

        it 'does not call EE::AllowedEmailDomains::UpdateService#execute' do
          expect_any_instance_of(EE::AllowedEmailDomains::UpdateService).not_to receive(:execute)

          subject
        end
      end

      context 'allowed_email_domains_list param is blank' do
        let(:params) { { allowed_email_domains_list: '' } }

        context 'as a group owner' do
          before do
            group.add_owner(user)
          end

          it 'calls EE::AllowedEmailDomains::UpdateService#execute' do
            expect_any_instance_of(EE::AllowedEmailDomains::UpdateService).to receive(:execute)

            subject
          end

          it 'update is successful' do
            expect(subject).to be(true)
          end

          it 'deletes existing allowed_email_domain record' do
            expect { subject }.to change { group.reload.allowed_email_domains.size }.from(1).to(0)
          end
        end

        context 'as a normal user' do
          it 'calls EE::AllowedEmailDomains::UpdateService#execute' do
            expect_any_instance_of(EE::AllowedEmailDomains::UpdateService).to receive(:execute)

            subject
          end

          it 'update is not successful' do
            expect(subject).to be(false)
          end

          it 'registers an error' do
            subject

            expect(group.errors[:allowed_email_domains]).to include('cannot be changed by you')
          end

          it 'does not delete existing allowed_email_domain record' do
            expect { subject }.not_to change { group.reload.allowed_email_domains.size }
          end
        end
      end
    end
  end

  context 'updating protected params' do
    let(:attrs) { { shared_runners_minutes_limit: 1000, extra_shared_runners_minutes_limit: 100 } }

    context 'as an admin' do
      let(:user) { create(:admin) }

      context 'when admin mode is enabled', :enable_admin_mode do
        it 'updates the attributes' do
          update_group(group, user, attrs)

          expect(group.shared_runners_minutes_limit).to eq(1000)
          expect(group.extra_shared_runners_minutes_limit).to eq(100)
        end
      end

      context 'when admin mode is disabled' do
        it 'ignores the attributes' do
          update_group(group, user, attrs)

          expect(group.shared_runners_minutes_limit).to be_nil
          expect(group.extra_shared_runners_minutes_limit).to be_nil
        end
      end
    end

    context 'as a regular user' do
      it 'ignores the attributes' do
        update_group(group, user, attrs)

        expect(group.shared_runners_minutes_limit).to be_nil
        expect(group.extra_shared_runners_minutes_limit).to be_nil
      end
    end
  end

  context 'when updating enabled_foundational_flows' do
    include_context 'with AI features licensed'

    let_it_be(:fix_pipeline) do
      create(:ai_catalog_foundational_flow, :fix_pipeline, :with_item)
    end

    let_it_be(:code_review) do
      create(:ai_catalog_foundational_flow, :code_review, :with_item)
    end

    let_it_be(:user) { create(:user) }
    let_it_be_with_reload(:group) { create(:group, :public) }
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:project) { create(:project, group: group) }

    let(:params) do
      {
        enabled_foundational_flows: [fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference]
      }
    end

    before_all do
      group.add_owner(user)
    end

    it 'schedules cascade worker with user_id', :sidekiq_inline do
      expect(Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async).with(
        group.id,
        [],
        user.id,
        {
          'enabled_foundational_flows' => [
            fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference
          ]
        }
      )

      update_group(group, user, params)
    end

    context 'when the flow selection changes and the save gives the code review flow consent' do
      let(:params) { super().merge(create_code_review_flow_consent: true) }

      before do
        stub_feature_flags(rate_limit_cascading_settings_updates: false)
        allow(group).to receive(:has_active_add_on_purchase?).and_call_original
        allow(group).to receive(:has_active_add_on_purchase?).with([:duo_enterprise]).and_return(true)
      end

      it 'gives the consent and schedules the cascade worker with the flow selection' do
        expect(Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async).with(
          group.id,
          [],
          user.id,
          { 'enabled_foundational_flows' => params[:enabled_foundational_flows] }
        )

        expect { update_group(group, user, params) }
          .to change { group.consented_to?(:code_review_flow_dap_routing) }.from(false).to(true)
      end
    end

    context 'when the cascade_duo_settings_by_name feature flag is disabled' do
      before do
        stub_feature_flags(cascade_duo_settings_by_name: false)
      end

      it 'schedules cascade worker with the setting values' do
        expect(Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async).with(
          group.id,
          {
            enabled_foundational_flows: [
              fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference
            ]
          },
          user.id
        )

        update_group(group, user, params)
      end
    end

    context 'when the submitted flows match the current selection in a different order' do
      let(:params) do
        {
          enabled_foundational_flows: [
            code_review.foundational_flow_reference, fix_pipeline.foundational_flow_reference
          ]
        }
      end

      before do
        Ai::Catalog::FoundationalFlows::SyncService.new(
          container: group, target_ids: [fix_pipeline.catalog_item.id, code_review.catalog_item.id]
        ).execute!
      end

      it 'does not schedule the cascade worker' do
        expect(Namespaces::CascadeDuoSettingsWorker).not_to receive(:perform_async)

        update_group(group, user, params)
      end

      it 'does not audit a flow change' do
        expect(Ai::EnabledFoundationalFlowsAuditor).not_to receive(:new)

        update_group(group, user, params)
      end

      context 'when the rate_limit_cascading_settings_updates feature flag is disabled' do
        before do
          stub_feature_flags(rate_limit_cascading_settings_updates: false)
        end

        it 'schedules the cascade worker with the flow selection' do
          expect(Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async).with(
            group.id,
            [],
            user.id,
            { 'enabled_foundational_flows' => params[:enabled_foundational_flows] }
          )

          update_group(group, user, params)
        end

        context 'when the save gives the code review flow consent' do
          let(:params) { super().merge(create_code_review_flow_consent: true) }

          before do
            allow(group).to receive(:has_active_add_on_purchase?).and_call_original
            allow(group).to receive(:has_active_add_on_purchase?).with([:duo_enterprise]).and_return(true)
          end

          it 'gives the consent without scheduling the cascade worker' do
            expect(Namespaces::CascadeDuoSettingsWorker).not_to receive(:perform_async)

            expect { update_group(group, user, params) }
              .to change { group.consented_to?(:code_review_flow_dap_routing) }.from(false).to(true)
          end
        end
      end

      context 'when another cascading setting changes' do
        let(:params) do
          super().merge(duo_remote_flows_enabled: !group.namespace_settings.duo_remote_flows_enabled)
        end

        it 'schedules the cascade worker without the flow selection' do
          expect(Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async).with(
            group.id,
            %w[duo_remote_flows_enabled],
            user.id,
            {}
          )

          update_group(group, user, params)
        end
      end
    end

    it 'records the flows available to the group as seen', :sidekiq_inline do
      update_group(group, user, params)

      expect(group.reload.ai_settings.seen_foundational_flow_references).to match_array(
        ::Ai::Catalog::FoundationalFlow.available_for_group(group).map(&:foundational_flow_reference)
      )
    end

    it 'does not record seen flows when the selection is not submitted', :sidekiq_inline do
      update_group(group, user, { name: group.name })

      expect(group.reload.ai_settings.seen_foundational_flow_references).to eq([])
    end

    it 'keeps the seen flows of an earlier save on a save that does not submit the selection', :sidekiq_inline do
      update_group(group, user, params)
      group.ai_settings.update!(seen_foundational_flow_references: [fix_pipeline.foundational_flow_reference])

      update_group(group, user, { name: 'Renamed' })

      expect(group.reload.ai_settings.seen_foundational_flow_references)
        .to eq([fix_pipeline.foundational_flow_reference])
    end

    it 'does not record seen flows while the group readiness card is off', :sidekiq_inline do
      stub_feature_flags(duo_group_agent_readiness_settings: false)

      update_group(group, user, params)

      expect(group.reload.ai_settings.seen_foundational_flow_references).to eq([])
    end

    context 'when flow selection is cleared', :sidekiq_inline do
      let(:params) { { enabled_foundational_flows: [] } }

      before do
        group.namespace_settings.update!(enabled_foundational_flows: [fix_pipeline.foundational_flow_reference])
        Ai::Catalog::FoundationalFlows::SyncService.new(
          container: group, target_ids: [fix_pipeline.catalog_item.id]
        ).execute!
      end

      it 'removes all enabled flows' do
        update_group(group, user, params)

        expect(group.selected_foundational_flow_references).to be_empty
      end

      context 'when the flow selection is sent as nil' do
        let(:params) { { enabled_foundational_flows: nil } }

        it 'removes all enabled flows' do
          update_group(group, user, params)

          expect(group.selected_foundational_flow_references).to be_empty
        end
      end
    end

    context 'when verifying no duplicate service calls', :sidekiq_inline do
      it 'calls SeedFoundationalFlowsService exactly once' do
        seed_call_count = 0

        allow(Ai::Catalog::Flows::SeedFoundationalFlowsService).to receive(:new).and_wrap_original do |method, **args|
          seed_call_count += 1
          method.call(**args)
        end

        update_group(group, user, params)

        expect(seed_call_count).to eq(1),
          "Expected SeedFoundationalFlowsService to be called once, but was called #{seed_call_count} times"
      end

      it 'syncs the flow selection of the parent group exactly once' do
        parent_sync_count = 0

        allow(Ai::Catalog::FoundationalFlows::SyncService).to receive(:new).and_wrap_original do |method, **kwargs|
          parent_sync_count += 1 if kwargs[:container] == group
          method.call(**kwargs)
        end

        update_group(group, user, params)

        expect(parent_sync_count).to eq(1),
          "Expected parent group sync to be called once, but was called #{parent_sync_count} times"
      end

      it 'syncs the flow selection of each descendant group exactly once' do
        subgroup_sync_count = 0

        allow(Ai::Catalog::FoundationalFlows::SyncService).to receive(:new).and_wrap_original do |method, **kwargs|
          subgroup_sync_count += 1 if kwargs[:container] == subgroup
          method.call(**kwargs)
        end

        update_group(group, user, params)

        expect(subgroup_sync_count).to eq(1),
          "Expected subgroup sync to be called once, but was called #{subgroup_sync_count} times"
      end

      it 'calls SyncFoundationalFlowsService for parent group exactly once' do
        parent_service_count = 0

        allow(Ai::Catalog::Flows::SyncFoundationalFlowsService).to receive(:new)
          .and_wrap_original do |method, container, **args|
            parent_service_count += 1 if container.is_a?(Group) && container.id == group.id
            method.call(container, **args)
          end

        update_group(group, user, params)

        expect(parent_service_count).to eq(1),
          "Expected SyncFoundationalFlowsService for parent to be called once, " \
            "but was called #{parent_service_count} times"
      end
    end

    context 'foundational_agents_statuses audit' do
      include_context 'with mocked Foundational Chat Agents'

      let_it_be(:user) { create(:user) }
      let_it_be_with_reload(:group) { create(:group, :public) }

      before_all do
        group.add_owner(user)
      end

      context 'when foundational_agents_statuses param is absent', :sidekiq_inline do
        it 'does not call FoundationalAgentStatusAuditor' do
          expect(::Ai::FoundationalAgentStatusAuditor).not_to receive(:new)

          update_group(group, user, { name: group.name })
        end
      end

      context 'when foundational_agents_statuses param is present', :sidekiq_inline do
        let(:new_statuses) do
          [
            { reference: foundational_chat_agent_1_ref, enabled: true },
            { reference: foundational_chat_agent_2_ref, enabled: false }
          ]
        end

        it 'calls FoundationalAgentStatusAuditor with before/after statuses' do
          expect(::Ai::FoundationalAgentStatusAuditor).to receive(:new).with(
            hash_including(
              current_user: user,
              scope: group,
              previous_statuses: contain_exactly(
                hash_including(reference: foundational_chat_agent_1_ref, enabled: nil),
                hash_including(reference: foundational_chat_agent_2_ref, enabled: nil)
              ),
              new_statuses: new_statuses,
              default_enabled: true
            )
          ).and_call_original

          update_group(group, user, { foundational_agents_statuses: new_statuses })
        end

        it 'records every agent as seen' do
          update_group(group, user, { foundational_agents_statuses: new_statuses })

          expect(group.reload.ai_settings.seen_foundational_agent_references)
            .to match_array([foundational_chat_agent_1_ref, foundational_chat_agent_2_ref])
        end

        context 'when an agent appeared after the group last saved' do
          before do
            group.ai_settings.update!(seen_foundational_agent_references: [foundational_chat_agent_1_ref])
          end

          it 'hands the auditor the new agent as off, which it was until this save' do
            expect(::Ai::FoundationalAgentStatusAuditor).to receive(:new).with(
              hash_including(
                previous_statuses: contain_exactly(
                  hash_including(reference: foundational_chat_agent_1_ref, enabled: nil),
                  hash_including(reference: foundational_chat_agent_2_ref, enabled: false)
                )
              )
            ).and_call_original

            update_group(group, user, { foundational_agents_statuses: new_statuses })
          end
        end

        context 'on a subgroup, which only shows the agents of its top-level group' do
          let_it_be(:subgroup) { create(:group, parent: group) }

          it 'drops the statuses and audits no status change' do
            expect { update_group(subgroup, user, { foundational_agents_statuses: new_statuses }) }
              .not_to change { AuditEventReader.where(event_name: 'foundational_agent_status_updated').count }

            expect(subgroup.reload.foundational_agents_statuses).to all(include(enabled: nil))
          end
        end
      end
    end

    context 'strip_blocked_foundational_flows!', :sidekiq_inline do
      let(:fix_pipeline_gated) { false }
      let(:code_review_gated) { false }

      before do
        allow(fix_pipeline).to receive(:blocked_by_settings_for?).and_return(fix_pipeline_gated)
        allow(code_review).to receive(:blocked_by_settings_for?).and_return(code_review_gated)
      end

      context 'when all flows pass their feature flag check' do
        it 'passes all refs through to the cascade worker unchanged' do
          update_group(group, user, params)

          expect(group.selected_foundational_flow_references).to match_array([
            fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference
          ])
        end
      end

      context 'when one flow fails its feature flag check' do
        let(:fix_pipeline_gated) { true }

        it 'strips the gated refeferences' do
          update_group(group, user, params)

          expect(group.selected_foundational_flow_references).to match_array([code_review.foundational_flow_reference])
        end
      end

      context 'when all flows fail their feature flag check' do
        let(:fix_pipeline_gated) { true }
        let(:code_review_gated) { true }

        it 'results in an empty flow selection' do
          update_group(group, user, params)

          expect(group.selected_foundational_flow_references).to be_empty
        end
      end

      context 'when a ref is no longer registered' do
        let(:params) do
          {
            enabled_foundational_flows: [
              'convert_to_gl_ci/v1', fix_pipeline.foundational_flow_reference
            ]
          }
        end

        it 'saves and keeps only the registered refs' do
          expect(update_group(group, user, params)).to be_truthy

          expect(group.selected_foundational_flow_references).to match_array([fix_pipeline.foundational_flow_reference])
        end
      end

      context 'when a selected flow is blocked only by its feature flag' do
        let(:fix_pipeline_gated) { true }
        let(:blocked_only_by_flag) { true }
        let(:params) { { enabled_foundational_flows: [code_review.foundational_flow_reference] } }

        before do
          allow(fix_pipeline).to receive(:blocked_by_feature_flag_for?).with(group).and_return(true)
          allow(fix_pipeline).to receive(:blocked_by_settings_for?)
            .with(group, check_feature_flag: false)
            .and_return(!blocked_only_by_flag)

          Ai::Catalog::FoundationalFlows::SyncService.new(
            container: group, target_ids: [fix_pipeline.catalog_item.id, code_review.catalog_item.id]
          ).execute!
        end

        it 'keeps the flow selected and audits no change' do
          expect(::Ai::EnabledFoundationalFlowsAuditor).not_to receive(:new)

          update_group(group, user, params)

          expect(group.selected_foundational_flow_references).to match_array([
            fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference
          ])
        end

        context 'when the flow is also submitted' do
          let(:params) do
            {
              enabled_foundational_flows: [
                fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference
              ]
            }
          end

          it 'keeps the flow selected' do
            update_group(group, user, params)

            expect(group.selected_foundational_flow_references).to match_array([
              fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference
            ])
          end
        end

        context 'when a visible flow is deselected' do
          let(:params) { { enabled_foundational_flows: [] } }

          it 'removes only the visible flow' do
            update_group(group, user, params)

            expect(group.selected_foundational_flow_references).to match_array([
              fix_pipeline.foundational_flow_reference
            ])
          end
        end

        context 'when the flow is also blocked by another setting' do
          let(:blocked_only_by_flag) { false }

          it 'removes the flow' do
            update_group(group, user, params)

            expect(group.selected_foundational_flow_references).to match_array([
              code_review.foundational_flow_reference
            ])
          end
        end

        context 'when the flow is not offered to the group' do
          before do
            allow(fix_pipeline).to receive(:offered_to?).with(group).and_return(false)
          end

          it 'removes the flow' do
            update_group(group, user, params)

            expect(group.selected_foundational_flow_references).to match_array([
              code_review.foundational_flow_reference
            ])
          end
        end

        context 'when updating a subgroup' do
          it 'keeps no flows of its own, so it falls back to its top-level group' do
            own_subgroup = create(:group, parent: group)
            Ai::Catalog::FoundationalFlows::SyncService.new(
              container: own_subgroup, target_ids: [fix_pipeline.catalog_item.id]
            ).execute!

            update_group(own_subgroup, user, { enabled_foundational_flows: [] })

            expect(own_subgroup.selected_foundational_flow_references).to be_empty
          end
        end
      end

      context 'when a selected flow no longer has a definition' do
        it 'removes the flow' do
          removed_flow_item = create(:ai_catalog_flow, :public, :with_released_version,
            foundational_flow_reference: 'removed_flow/v1')
          Ai::Catalog::FoundationalFlows::SyncService.new(
            container: group, target_ids: [removed_flow_item.id]
          ).execute!

          update_group(group, user, params)

          expect(group.selected_foundational_flow_references).to match_array([
            fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference
          ])
        end
      end

      context 'when a flow blocked only by its feature flag was not selected' do
        let(:fix_pipeline_gated) { true }

        before do
          allow(fix_pipeline).to receive(:blocked_by_feature_flag_for?).with(group).and_return(true)
          allow(fix_pipeline).to receive(:blocked_by_settings_for?)
            .with(group, check_feature_flag: false)
            .and_return(false)
        end

        it 'does not select it' do
          update_group(group, user, params)

          expect(group.selected_foundational_flow_references).to match_array([code_review.foundational_flow_reference])
        end
      end
    end

    context 'when stripping flows on GitLab Dedicated', :sidekiq_inline do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        stub_application_setting(gitlab_dedicated_instance: true, instance_level_ai_beta_features_enabled: true)
        allow(::Ai::Catalog::FoundationalFlows::EnabledFlowsClient).to receive(:enabled?).and_return(false)
      end

      it 'keeps a flow its settings allow when the per-instance lookup fails' do
        allow(code_review).to receive(:available_on).and_return(%i[gitlab_com dedicated_enabled_instances])

        update_group(group, user, params)

        expect(group.selected_foundational_flow_references).to match_array([
          fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference
        ])
      end

      it 'strips a flow that is not available on this deployment' do
        allow(code_review).to receive(:available_on).and_return(%i[gitlab_com])

        update_group(group, user, params)

        expect(group.selected_foundational_flow_references).to match_array([fix_pipeline.foundational_flow_reference])
      end

      it 'strips a flow whose feature flag is off' do
        allow(code_review).to receive(:feature_flag).and_return('strip_test_flow_flag')
        allow(Feature).to receive(:enabled?).and_call_original
        allow(Feature).to receive(:enabled?).with(:strip_test_flow_flag, anything).and_return(false)

        update_group(group, user, params)

        expect(group.selected_foundational_flow_references).to match_array([fix_pipeline.foundational_flow_reference])
      end
    end

    context 'capture_previous_foundational_flow_refs' do
      context 'when enabled_foundational_flows param is absent', :sidekiq_inline do
        it 'does not call EnabledFoundationalFlowsAuditor' do
          expect(::Ai::EnabledFoundationalFlowsAuditor).not_to receive(:new)

          update_group(group, user, { name: group.name })
        end
      end

      context 'when enabled_foundational_flows param is present and group has no prior flows', :sidekiq_inline do
        it 'calls EnabledFoundationalFlowsAuditor with empty previous_flow_refs' do
          expect(::Ai::EnabledFoundationalFlowsAuditor).to receive(:new).with(
            hash_including(
              current_user: user,
              group: group,
              previous_flow_refs: [],
              new_flow_refs: [fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference]
            )
          ).and_call_original

          update_group(group, user, params)
        end
      end

      context 'when enabled_foundational_flows param is present and group already has flows', :sidekiq_inline do
        before do
          group.namespace_settings.update!(enabled_foundational_flows: [fix_pipeline.foundational_flow_reference])
          Ai::Catalog::FoundationalFlows::SyncService.new(
            container: group, target_ids: [fix_pipeline.catalog_item.id]
          ).execute!
        end

        it 'calls EnabledFoundationalFlowsAuditor with previous refs captured before the update' do
          expect(::Ai::EnabledFoundationalFlowsAuditor).to receive(:new).with(
            hash_including(
              current_user: user,
              group: group,
              previous_flow_refs: [fix_pipeline.foundational_flow_reference],
              new_flow_refs: [fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference]
            )
          ).and_call_original

          update_group(group, user, params)
        end
      end
    end
  end

  context 'updating insight_attributes.project_id param' do
    let(:attrs) { { insight_attributes: { project_id: private_project.id } } }

    shared_examples 'successful update of the Insights project' do
      it 'updates the Insights project' do
        update_group(group, user, attrs)

        expect(group.insight.project).to eq(private_project)
      end
    end

    shared_examples 'ignorance of the Insights project ID' do
      it 'ignores the Insights project ID' do
        update_group(group, user, attrs)

        expect(group.insight).to be_nil
      end
    end

    context 'when project is not in the group' do
      let(:private_project) { create(:project, :private) }

      context 'when user can read the project' do
        before do
          private_project.add_maintainer(user)
        end

        it_behaves_like 'ignorance of the Insights project ID'
      end

      context 'when user cannot read the project' do
        it_behaves_like 'ignorance of the Insights project ID'
      end
    end

    context 'when project is in the group' do
      let(:private_project) { create(:project, :private, group: group) }

      context 'when user can read the project' do
        before do
          private_project.add_maintainer(user)
        end

        it_behaves_like 'successful update of the Insights project'
      end

      context 'when user cannot read the project' do
        it_behaves_like 'ignorance of the Insights project ID'
      end
    end
  end

  context 'updating analytics_dashboards_pointer_attributes.target_project_id param' do
    let(:attrs) { { analytics_dashboards_pointer_attributes: { target_project_id: private_project.id } } }
    let(:private_project) do
      create(:project, :private, group: group).tap do |project|
        project.add_maintainer(user)
      end
    end

    it 'updates the Analytics Dashboards pointer project' do
      update_group(group, user, attrs)

      expect(group.analytics_dashboards_pointer.target_project).to eq(private_project)
    end

    context 'when passing a bogus target project' do
      let(:attrs) { { analytics_dashboards_pointer_attributes: { target_project_id: create(:project).id } } }

      it 'fails' do
        success = update_group(group, user, attrs)

        expect(success).to be(false)
        expect(group).to be_invalid
      end
    end

    context 'when pointer project is empty' do
      let(:existing_pointer) do
        create(:analytics_dashboards_pointer, namespace: group, target_project: private_project)
      end

      let(:attrs) { { analytics_dashboards_pointer_attributes: { id: existing_pointer.id, target_project_id: '' } } }

      it 'removes pointer project' do
        update_group(group, user, attrs)

        expect(group.reload.analytics_dashboards_pointer).to be_nil
      end
    end
  end

  context 'updating user cap params' do
    let_it_be(:user) { create(:user) }
    let_it_be_with_refind(:group) do
      create(:group, :public,
        namespace_settings: create(:namespace_settings, seat_control: :user_cap, new_user_signups_cap: 1))
    end

    let_it_be(:member) { create(:group_member, :awaiting, :maintainer, source: group) }

    before_all do
      group.add_owner(user)
    end

    subject(:update_cap) { update_group(group, user, attrs) }

    context 'when disabling the setting' do
      let(:attrs) { { seat_control: :off, new_user_signups_cap: nil } }

      it 'auto approves pending members' do
        update_cap

        expect(member.reload).to be_active
      end
    end

    context 'when disabling the setting and leaving the new_user_signups_cap value' do
      let(:attrs) { { seat_control: :off } }

      it 'auto approves pending members' do
        update_cap

        expect(member.reload).to be_active
      end
    end

    context 'when not disabling the setting' do
      let(:attrs) { { new_user_signups_cap: 25 } }

      it 'does not auto approve pending members' do
        update_cap

        expect(member.reload).to be_awaiting
      end
    end

    context 'when switching to block seat overages', :sidekiq_inline do
      let(:attrs) { { seat_control: :block_overages, new_user_signups_cap: nil } }

      it 'removes all pending members' do
        update_cap

        expect(group.members.map(&:user_id)).to eq([user.id])
      end
    end
  end

  context 'when rate limiting updates that cascade settings' do
    include_context 'with AI features licensed'

    let_it_be(:user) { create(:user) }
    let_it_be_with_refind(:group) { create(:group, :public) }

    let(:throttled_message) { 'Too many changes to inherited settings. Try again later.' }

    before_all do
      group.add_owner(user)
      group.namespace_settings.update!(duo_remote_flows_enabled: true)
    end

    def remote_flows_enabled
      group.namespace_settings.reload.duo_remote_flows_enabled
    end

    def toggle_remote_flows
      update_group(group, user, { duo_remote_flows_enabled: !remote_flows_enabled })
    end

    it 'rejects the update once the group goes over the limit', :aggregate_failures do
      10.times { expect(toggle_remote_flows).to be(true) }

      expect(Namespaces::CascadeDuoSettingsWorker).not_to receive(:perform_async)
      expect { expect(toggle_remote_flows).to be(false) }.not_to change { remote_flows_enabled }
      expect(group.errors[:base]).to contain_exactly(throttled_message)
    end

    it 'rejects the update when the user is over the limit', :aggregate_failures do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
        .with(:user_cascading_settings_update, scope: { user: user }).and_return(true)

      expect { expect(toggle_remote_flows).to be(false) }.not_to change { remote_flows_enabled }
      expect(group.errors[:base]).to contain_exactly(throttled_message)
    end

    it 'does not count updates that do not cascade', :aggregate_failures do
      expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)
        .with(:group_cascading_settings_update, any_args)

      expect(update_group(group, user, { name: 'renamed group' })).to be(true)
      expect(update_group(group, user, { duo_remote_flows_enabled: remote_flows_enabled })).to be(true)
    end

    it 'does not check the limit for a save without a current user', :aggregate_failures do
      group.namespace_settings.update!(duo_auto_mode_enabled: false)

      expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)
        .with(:group_cascading_settings_update, any_args)

      expect(update_group(group, nil, { duo_auto_mode_enabled: true })).to be(true)
      expect(group.namespace_settings.reload.duo_auto_mode_enabled).to be(true)
    end

    context 'when duo_availability changes' do
      before do
        group.namespace_settings.update!(duo_features_enabled: true, lock_duo_features_enabled: false)
      end

      it 'counts the change' do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:group_cascading_settings_update, scope: { group: group }).and_call_original

        expect(update_group(group, user, { duo_availability: 'default_off' })).to be(true)
      end

      it 'does not count the current value' do
        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)
          .with(:group_cascading_settings_update, any_args)

        expect(update_group(group, user, { duo_availability: 'default_on' })).to be(true)
      end

      it 'rejects the change once the group goes over the limit', :aggregate_failures do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:group_cascading_settings_update, scope: { group: group }).and_return(true)

        expect(update_group(group, user, { duo_availability: 'default_off' })).to be(false),
          'duo_availability is applied after the rate limit check, so dirty tracking on ' \
            'duo_features_enabled cannot see it and duo_availability_changing? has to compare it'
        expect(group.errors[:base]).to contain_exactly(throttled_message)
        expect(NamespaceSetting.where(namespace_id: group.id).pick(:duo_features_enabled)).to be(true)
      end
    end

    context 'when only a lock changes' do
      it 'counts turning the lock on' do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:group_cascading_settings_update, scope: { group: group }).and_call_original

        expect(update_group(group, user, { lock_duo_remote_flows_enabled: true })).to be(true)
      end

      it 'does not count turning the lock off' do
        group.namespace_settings.update!(lock_duo_remote_flows_enabled: true)

        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)
          .with(:group_cascading_settings_update, any_args)

        expect(update_group(group, user, { lock_duo_remote_flows_enabled: false })).to be(true)
      end

      it 'rejects turning the lock on once the group goes over the limit', :aggregate_failures do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:group_cascading_settings_update, scope: { group: group }).and_return(true)

        expect(update_group(group, user, { lock_duo_remote_flows_enabled: true })).to be(false)
        expect(group.errors[:base]).to contain_exactly(throttled_message)
        expect(group.namespace_settings.reload.lock_duo_remote_flows_enabled).to be(false)
      end
    end

    context 'when only a lock changes on a setting without a cascade job' do
      %i[
        lock_math_rendering_limits_enabled
        lock_resource_access_token_notify_inherited
        lock_require_sha_for_merge
      ].each do |lock|
        context "with #{lock}" do
          it 'counts turning the lock on' do
            allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
            expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
              .with(:group_cascading_settings_update, scope: { group: group }).and_call_original

            expect(update_group(group, user, { lock => true })).to be(true)
          end

          it 'does not count turning the lock off' do
            group.namespace_settings.update!(lock => true)

            expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)
              .with(:group_cascading_settings_update, any_args)

            expect(update_group(group, user, { lock => false })).to be(true)
          end

          it 'rejects turning the lock on once the group goes over the limit', :aggregate_failures do
            allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
            allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
              .with(:group_cascading_settings_update, scope: { group: group }).and_return(true)

            expect(update_group(group, user, { lock => true })).to be(false)
            expect(group.errors[:base]).to contain_exactly(throttled_message)
            expect(group.namespace_settings.reload.public_send(lock)).to be(false)
          end
        end
      end
    end

    context 'when the foundational flow selection is submitted' do
      let_it_be(:fix_pipeline) { create(:ai_catalog_foundational_flow, :fix_pipeline, :with_item) }
      let_it_be(:code_review) { create(:ai_catalog_foundational_flow, :code_review, :with_item) }

      before do
        Ai::Catalog::FoundationalFlows::SyncService.new(
          container: group, target_ids: [fix_pipeline.catalog_item.id]
        ).execute!
      end

      it 'counts a changed selection' do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:group_cascading_settings_update, scope: { group: group }).and_call_original

        update_group(group, user, {
          enabled_foundational_flows: [
            fix_pipeline.foundational_flow_reference, code_review.foundational_flow_reference
          ]
        })
      end

      it 'does not count the same selection in a different order' do
        Ai::Catalog::FoundationalFlows::SyncService.new(
          container: group, target_ids: [fix_pipeline.catalog_item.id, code_review.catalog_item.id]
        ).execute!

        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)
          .with(:group_cascading_settings_update, any_args)

        update_group(group, user, {
          enabled_foundational_flows: [
            code_review.foundational_flow_reference, fix_pipeline.foundational_flow_reference
          ]
        })
      end
    end

    context 'when the rate_limit_cascading_settings_updates feature flag is disabled' do
      before do
        stub_feature_flags(rate_limit_cascading_settings_updates: false)
      end

      it 'does not check the rate limit' do
        expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)
          .with(:group_cascading_settings_update, any_args)

        expect(toggle_remote_flows).to be(true)
      end
    end
  end

  context 'when a foundational flow setting lock changes' do
    using RSpec::Parameterized::TableSyntax

    include_context 'with AI features licensed'

    let_it_be(:user) { create(:user) }
    let_it_be(:root) { create(:group, owners: user) }
    let_it_be_with_refind(:group) { create(:group, parent: root) }

    where(:lock, :availability) do
      :lock_duo_foundational_flows_enabled | :duo_foundational_flows_availability
      :lock_duo_remote_flows_enabled       | :duo_remote_flows_availability
    end

    with_them do
      let(:setting) { lock.to_s.delete_prefix('lock_').to_sym }

      before do
        group.namespace_settings.update!(setting => false, lock => false)
        group.reset
      end

      it 'queues the foundational flows sync when only the lock turns on' do
        expect(Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker)
          .to receive(:perform_async).with(group.id, user.id)

        expect(update_group(group, user, { availability => false })).to be(true)
        expect(group.namespace_settings.reload.public_send(lock)).to be(true)
      end

      it 'queues the foundational flows sync when the lock turns off' do
        group.namespace_settings.update!(lock => true)
        group.reset

        expect(Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker)
          .to receive(:perform_async).with(group.id, user.id)

        expect(update_group(group, user, { lock => false })).to be(true)
      end

      it 'leaves the sync to the cascade when the value changes with the lock', :aggregate_failures do
        group.namespace_settings.update!(setting => true)
        group.reset

        expect(Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async)
          .with(group.id, array_including(setting.to_s), user.id, {})
        expect(Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker).not_to receive(:perform_async)

        expect(update_group(group, user, { availability => false })).to be(true)
        expect(group.namespace_settings.reload.public_send(lock)).to be(true)
      end

      it 'queues the sync without a user when there is no current user' do
        expect(Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker).to receive(:perform_async).with(group.id, nil)

        expect(update_group(group, nil, { availability => false })).to be(true)
      end
    end

    it 'does not queue the sync when neither lock changes', :aggregate_failures do
      new_value = !group.namespace_settings.duo_auto_mode_enabled

      expect(Ai::Catalog::Flows::CascadeSyncFoundationalFlowsWorker).not_to receive(:perform_async)

      expect(update_group(group, user, { duo_auto_mode_enabled: new_value })).to be(true)
      expect(group.namespace_settings.reload.duo_auto_mode_enabled).to eq(new_value)
    end
  end

  context 'when a cascading setting changes without a current user' do
    include_context 'with AI features licensed'

    let_it_be_with_refind(:group) { create(:group, :public) }

    before do
      group.namespace_settings.update!(duo_auto_mode_enabled: false)
    end

    it 'audits the setting change with a system author' do
      expect { update_group(group, nil, { duo_auto_mode_enabled: true }) }
        .to change { AuditEventReader.count }.by(1)

      expect(AuditEventReader.last.details).to include(
        author_name: '(System)',
        author_class: 'Gitlab::Audit::UnauthenticatedAuthor'
      )
    end

    it 'schedules the cascade worker without a user id' do
      expect(Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async)
        .with(group.id, %w[duo_auto_mode_enabled], nil, {})

      update_group(group, nil, { duo_auto_mode_enabled: true })
    end

    context 'when the cascade_duo_settings_by_name feature flag is disabled' do
      before do
        stub_feature_flags(cascade_duo_settings_by_name: false)
      end

      it 'schedules the cascade worker with the setting values and without a user id' do
        expect(Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async)
          .with(group.id, { duo_auto_mode_enabled: true }, nil)

        update_group(group, nil, { duo_auto_mode_enabled: true })
      end
    end
  end

  context 'when duo_auto_mode_availability matches the inherited availability' do
    include_context 'with AI features licensed'

    let_it_be_with_refind(:group) { create(:group, :public) }

    it 'does not store the value or schedule the cascade worker', :aggregate_failures do
      expect(Namespaces::CascadeDuoSettingsWorker).not_to receive(:perform_async)

      update_group(group, nil, { duo_auto_mode_availability: 'default_on' })

      expect(group.namespace_settings.reload.read_attribute(:duo_auto_mode_enabled)).to be_nil
    end
  end

  shared_examples 'when updating duo settings' do |setting_key, setting_val|
    let_it_be_with_reload(:user) { create(:user) }
    let_it_be_with_reload(:group) { create(:group, :public) }
    let(:params) { { setting_key => setting_val } }

    context 'as a normal user' do
      before_all do
        group.add_maintainer(user)
      end

      it 'does not change settings' do
        expect { update_group(group, user, params) }
          .not_to(change { group.namespace_settings.public_send(setting_key) })
      end
    end

    context 'as a group owner' do
      before_all do
        group.add_owner(user)
      end

      before do
        initial_value = !setting_val
        group.namespace_settings.update!(setting_key => initial_value)
      end

      it 'changes settings' do
        expect { update_group(group, user, params) }
          .to(change { group.namespace_settings.public_send(setting_key) }.to(setting_val))
      end

      context 'group has subgroups' do
        let(:subgroup) { create(:group, parent: group) }

        it 'runs worker that sets subgroup duo_features_enabled to match group', :sidekiq_inline do
          subgroup.namespace_settings.update!(setting_key => setting_val)

          update_group(group, user, params)

          expect(subgroup.reload.namespace_settings.reload.send(setting_key)).to eq(setting_val)
        end
      end
    end
  end

  context 'when updating duo_features_enabled' do
    include_context 'with AI features licensed'

    it_behaves_like 'when updating duo settings', :duo_features_enabled, false
  end

  context 'when updating duo_remote_flows_enabled' do
    include_context 'with AI features licensed'

    it_behaves_like 'when updating duo settings', :duo_remote_flows_enabled, false
  end

  context 'when updating ai_audit_events_storage_enabled' do
    include_context 'with AI features licensed'

    it_behaves_like 'when updating duo settings', :ai_audit_events_storage_enabled, true
  end

  context 'when updating ai_governance_enabled' do
    include_context 'with AI features licensed'

    it_behaves_like 'when updating duo settings', :ai_governance_enabled, true
  end

  %i[
    ai_governance_dap_dashboard_enabled
    ai_governance_external_agents_dashboard_enabled
    ai_governance_mcp_auditing_enabled
  ].each do |setting_name|
    context "when updating #{setting_name}" do
      include_context 'with AI features licensed'

      it_behaves_like 'when updating duo settings', setting_name, true
    end
  end

  context 'when updating ai_agent_governance_enforcement' do
    include_context 'with AI features licensed'

    # A fresh group per example keeps the accumulated group.errors (added when a
    # change is rejected) from leaking between examples.
    let_it_be(:user) { create(:user) }
    let(:group) { create(:group, :public) }

    before do
      group.add_owner(user)
    end

    it 'enqueues CascadeDuoSettingsWorker with the setting name' do
      expect(Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async).with(
        group.id,
        %w[ai_agent_governance_enforcement],
        user.id,
        {}
      )

      update_group(group, user, { ai_agent_governance_enforcement: 2 })
    end

    context 'when the cascade_duo_settings_by_name feature flag is disabled' do
      before do
        stub_feature_flags(cascade_duo_settings_by_name: false)
      end

      it 'enqueues CascadeDuoSettingsWorker with the new value' do
        expect(Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async).with(
          group.id,
          hash_including(ai_agent_governance_enforcement: 2),
          user.id
        )

        update_group(group, user, { ai_agent_governance_enforcement: 2 })
      end
    end

    context 'when a group with a stored value is set to nil', :sidekiq_inline do
      let(:subgroup) { create(:group, parent: group) }
      let(:project) { create(:project, group: subgroup) }

      before do
        group.namespace_settings.update!(ai_agent_governance_enforcement: 2)
        subgroup.namespace_settings.update_column(:ai_agent_governance_enforcement, 1)
      end

      it 'rejects it and keeps the descendant namespace values', :aggregate_failures do
        expect(update_group(group, user, { ai_agent_governance_enforcement: nil })).to be(false)

        expect(group.errors.full_messages)
          .to include("Namespace settings ai agent governance enforcement can't be blank")
        expect(group.namespace_settings.reload.read_attribute(:ai_agent_governance_enforcement)).to eq(2)
        expect(subgroup.namespace_settings.reload.read_attribute(:ai_agent_governance_enforcement)).to eq(1)
      end

      it 'does not write nil to project settings' do
        project.project_setting.update!(ai_agent_governance_enforcement: 1)

        expect { update_group(group, user, { ai_agent_governance_enforcement: nil }) }.not_to raise_error
        expect(project.project_setting.reload.read_attribute(:ai_agent_governance_enforcement)).to eq(1)
      end

      it 'keeps a locked descendant value and lock', :aggregate_failures do
        subgroup.namespace_settings.update_columns(
          ai_agent_governance_enforcement: 2, lock_ai_agent_governance_enforcement: true
        )

        expect(update_group(group, user, { ai_agent_governance_enforcement: nil })).to be(false)

        subgroup_settings = subgroup.namespace_settings.reload
        expect(subgroup_settings.read_attribute(:ai_agent_governance_enforcement)).to eq(2)
        expect(subgroup_settings.lock_ai_agent_governance_enforcement).to be(true)
      end

      it 'rejects a blank string and keeps the descendant namespace values', :aggregate_failures do
        expect(update_group(group, user, { ai_agent_governance_enforcement: '' })).to be(false)

        expect(group.namespace_settings.reload.read_attribute(:ai_agent_governance_enforcement)).to eq(2)
        expect(subgroup.namespace_settings.reload.read_attribute(:ai_agent_governance_enforcement)).to eq(1)
      end
    end
  end

  context 'when updating duo_foundational_flows_enabled' do
    include_context 'with AI features licensed'

    it_behaves_like 'when updating duo settings', :duo_foundational_flows_enabled, false
  end

  context 'when updating duo_scheduled_triggers_enabled' do
    include_context 'with AI features licensed'

    it_behaves_like 'when updating duo settings', :duo_scheduled_triggers_enabled, false
  end

  context 'when updating duo_code_suggestions_enabled' do
    include_context 'with AI features licensed'

    it_behaves_like 'when updating duo settings', :duo_code_suggestions_enabled, false
  end

  context 'when turning off duo_scheduled_triggers_enabled for a group', :sidekiq_inline do
    include_context 'with AI features licensed'

    let_it_be_with_reload(:user) { create(:user) }
    let_it_be_with_reload(:group) { create(:group, :public) }
    let_it_be(:project) { create(:project, group: group) }

    let(:params) { { duo_scheduled_triggers_enabled: false } }

    before_all do
      group.add_owner(user)
      # The factory leaves project_settings unpersisted, and the cascade is an
      # update_all: without a row there is nothing for it to write to.
      project.project_setting.save!
    end

    # Reads the raw column: the project column is NOT NULL DEFAULT true and
    # the cascade writes it with update_all, so it starts at the default.
    it 'cascades the value onto descendant project settings' do
      expect { update_group(group, user, params) }
        .to change { ProjectSetting.where(project_id: project.id).pick(:duo_scheduled_triggers_enabled) }
        .from(true).to(false)
    end

    it 'records an audit event' do
      update_group(group, user, params)

      event_names = AuditEvents::GroupAuditEvent.where(group_id: group.id).map { |e| e.details[:event_name] }

      expect(event_names).to include('duo_scheduled_automations_enabled_updated')
    end
  end

  context 'when updating lock_duo_features_enabled' do
    include_context 'with AI features licensed'

    let_it_be_with_reload(:user) { create(:user) }
    let_it_be_with_reload(:group) { create(:group, :public) }

    let(:params) { { lock_duo_features_enabled: true } }

    context 'as a normal user' do
      before_all do
        group.add_maintainer(user)
      end

      it 'does not change settings' do
        expect { update_group(group, user, params) }
         .not_to(change { group.namespace_settings.lock_duo_features_enabled })
      end
    end

    context 'as a group owner' do
      before_all do
        group.add_owner(user)
      end

      it 'changes the group settings' do
        expect { update_group(group, user, params) }
          .to(change { group.namespace_settings.lock_duo_features_enabled }.to(true))
      end
    end
  end

  context 'when duo_availability is set to always_on' do
    include_context 'with AI features licensed'

    let_it_be_with_reload(:user) { create(:user) }
    let_it_be_with_reload(:group) { create(:group, :public) }
    let_it_be_with_reload(:subgroup) { create(:group, parent: group) }

    before_all do
      group.add_owner(user)
    end

    before do
      group.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: false)
    end

    it 'enqueues CascadeDuoSettingsWorker with duo_features_enabled and lock_duo_features_enabled' do
      expect(Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async).with(
        group.id,
        array_including('duo_features_enabled', 'lock_duo_features_enabled'),
        user.id,
        {}
      )

      update_group(group, user, { duo_availability: 'always_on' })
    end

    it 'sets duo_features_enabled to true on the group namespace settings' do
      update_group(group, user, { duo_availability: 'always_on' })

      expect(group.namespace_settings.reload.duo_features_enabled).to be(true)
    end

    it 'sets lock_duo_features_enabled to true on the group namespace settings' do
      update_group(group, user, { duo_availability: 'always_on' })

      expect(group.namespace_settings.reload.lock_duo_features_enabled).to be(true)
    end

    it 'propagates duo_features_enabled: true to subgroups', :sidekiq_inline do
      subgroup.namespace_settings.update!(duo_features_enabled: false)

      update_group(group, user, { duo_availability: 'always_on' })

      expect(subgroup.namespace_settings.reload.duo_features_enabled).to be(true)
    end
  end

  context 'when the group Duo availability is admin-locked' do
    include_context 'with AI features licensed'

    # A fresh group per example keeps the accumulated group.errors (added when a
    # locked change is rejected) from leaking between examples.
    let(:user) { create(:user) }
    let(:group) { create(:group, :public) }

    before do
      group.add_owner(user)
      group.namespace_settings.update!(
        duo_features_enabled: false,
        lock_duo_features_enabled: true,
        admin_locked_duo_features_enabled: true
      )
    end

    it 'does not let an owner change duo_features_enabled' do
      expect { update_group(group, user, { duo_features_enabled: true }) }
        .not_to change { group.namespace_settings.reload.duo_features_enabled }.from(false)
    end

    it 'does not let an owner change lock_duo_features_enabled' do
      expect { update_group(group, user, { lock_duo_features_enabled: false }) }
        .not_to change { group.namespace_settings.reload.lock_duo_features_enabled }.from(true)
    end

    it 'does not let an owner change duo_availability' do
      expect { update_group(group, user, { duo_availability: 'default_on' }) }
        .not_to change { group.namespace_settings.reload.duo_availability }.from(:never_on)
    end

    it 'fails the update and surfaces a validation error on the group' do
      expect(update_group(group, user, { duo_availability: 'default_on' })).to be(false)

      expect(group.errors[:duo_availability])
        .to include('is locked by an instance administrator and can only be changed by an instance administrator.')
    end

    it 'does not apply unrelated settings changes when a locked value is genuinely changed' do
      expect(update_group(group, user, { duo_availability: 'default_on', description: 'Updated description' }))
        .to be(false)

      expect(group.reload.description).not_to eq('Updated description')
      expect(group.namespace_settings.duo_availability).to eq(:never_on)
    end

    it 'ignores an unchanged duo_availability and still applies unrelated changes' do
      expect(update_group(group, user, { duo_availability: 'never_on', description: 'Updated description' }))
        .to be_truthy

      expect(group.reload.description).to eq('Updated description')
      expect(group.namespace_settings.duo_availability).to eq(:never_on)
      expect(group.errors[:duo_availability]).to be_empty
    end

    it 'ignores a nil locked param instead of treating it as a change' do
      expect(update_group(group, user, { duo_features_enabled: nil, description: 'Updated description' }))
        .to be_truthy

      expect(group.reload.description).to eq('Updated description')
      expect(group.namespace_settings.duo_features_enabled).to be(false)
      expect(group.errors[:duo_features_enabled]).to be_empty
    end

    context 'when the group is not admin-locked' do
      before do
        group.namespace_settings.update!(admin_locked_duo_features_enabled: false)
      end

      it 'lets an owner change duo_availability' do
        expect { update_group(group, user, { duo_availability: 'default_on' }) }
          .to change { group.namespace_settings.reload.duo_availability }.from(:never_on).to(:default_on)
      end
    end

    context 'when Amazon Q is connected' do
      let(:locked_message) do
        'is locked by an instance administrator and can only be changed by an instance administrator.'
      end

      # The row deliberately keeps the pre-lock default_on availability: the admin lock services never
      # sync it, so this is the state a real locked group is in.
      let!(:integration) { create(:amazon_q_integration, instance: false, group: group) }

      before do
        allow(::Ai::AmazonQ).to receive(:connected?).and_return(true)
      end

      it 'does not let an owner enable Amazon Q auto review' do
        expect(PropagateIntegrationWorker).not_to receive(:perform_async)

        expect { update_group(group, user, { amazon_q_auto_review_enabled: true }) }
          .not_to change { integration.reload.auto_review_enabled }.from(false)
      end

      it 'fails the update and surfaces a validation error on the group' do
        expect(update_group(group, user, { amazon_q_auto_review_enabled: true })).to be(false)

        expect(group.errors[:amazon_q_auto_review_enabled]).to include(locked_message)
      end

      it 'lets an owner turn Amazon Q auto review off and syncs the integration availability' do
        integration.update!(auto_review_enabled: true)

        expect(update_group(group, user, { amazon_q_auto_review_enabled: false, description: 'Updated description' }))
          .to be_truthy

        expect(group.reload.description).to eq('Updated description')
        expect(integration.reload).to have_attributes(auto_review_enabled: false, availability: 'never_on')
      end

      it 'turns off auto review that was enabled before the lock on the next unrelated save' do
        integration.update!(auto_review_enabled: true)
        expect(PropagateIntegrationWorker).to receive(:perform_async).with(integration.id)

        expect(update_group(group, user, { description: 'Updated description' })).to be_truthy

        expect(integration.reload).to have_attributes(auto_review_enabled: false, availability: 'never_on')
      end

      context 'for a subgroup of the locked group' do
        let(:subgroup) { create(:group, parent: group) }
        let!(:subgroup_integration) { create(:amazon_q_integration, instance: false, group: subgroup) }

        it 'does not let an owner enable Amazon Q auto review on the subgroup' do
          expect(update_group(subgroup, user, { amazon_q_auto_review_enabled: true })).to be(false)

          expect(subgroup.errors[:amazon_q_auto_review_enabled]).to include(locked_message)
          expect(subgroup_integration.reload.auto_review_enabled).to be(false)
        end
      end

      context 'when the admin lock is always_on' do
        before do
          group.namespace_settings.update!(duo_features_enabled: true, lock_duo_features_enabled: true)
        end

        it 'lets an owner enable Amazon Q auto review' do
          expect(update_group(group, user, { amazon_q_auto_review_enabled: true })).to be_truthy

          expect(integration.reload).to have_attributes(auto_review_enabled: true, availability: 'default_on')
        end
      end
    end

    context 'when an instance admin uses the dedicated override service', :enable_admin_mode do
      let_it_be(:admin) { create(:admin) }

      before do
        stub_licensed_features(ai_features: true)
      end

      it 'can still change the admin-locked Duo availability' do
        response = ::Ai::DuoSettings::SetNamespaceOverrideService.new(
          namespace: group,
          current_user: admin,
          availability: 'always_on'
        ).execute

        expect(response).to be_success
        expect(group.namespace_settings.reload.duo_availability).to eq(:always_on)
      end
    end
  end

  context 'when updating duo_availability' do
    include_context 'with AI features licensed'

    let_it_be(:group, freeze: false) { create(:group, :public) }
    let_it_be(:service_account) { create(:user) }
    let_it_be_with_refind(:integration) { create(:amazon_q_integration, instance: false, group: group) }

    using RSpec::Parameterized::TableSyntax

    where(:duo_availability, :amazon_q_connected, :expected_result) do
      'never_on'    | true  | true
      'never_on'    | false | false
      'always_on'   | true  | false
      'always_on'   | false | false
      'default_off' | true  | false
      'default_off' | false | false
    end

    with_them do
      let(:params) { { duo_availability: duo_availability } }

      before do
        allow(::Ai::AmazonQ).to receive(:connected?).and_return(amazon_q_connected)
        Ai::Setting.for_organization(group.organization).update!(amazon_q_service_account_user_id: service_account.id)
      end

      it 'calls the service when conditions are met' do
        if expected_result
          expect_next_instance_of(::Ai::ServiceAccountMemberRemoveService, user, group, service_account) do |service|
            expect(service).to receive(:execute)
          end
        else
          expect(::Ai::ServiceAccountMemberRemoveService).not_to receive(:new)
        end

        update_group(group, user, params)
      end
    end

    context 'when updating Amazon Q auto_review_enabled' do
      let(:params) { { duo_availability: 'default_on', amazon_q_auto_review_enabled: true } }

      it 'does not change Amazon Q integration' do
        expect(PropagateIntegrationWorker).not_to receive(:perform_async)
        expect { update_group(group, user, params) }.not_to change {
          group.amazon_q_integration.reload.auto_review_enabled
        }
      end

      context 'when Amazon Q is connected' do
        before do
          allow(::Ai::AmazonQ).to receive(:connected?).and_return(true)
        end

        it 'changes Amazon Q integration values' do
          expect(PropagateIntegrationWorker).to receive(:perform_async).with(integration.id)
          expect { update_group(group, user, params) }.to change {
            group.amazon_q_integration.reload.auto_review_enabled
          }.from(false).to(true)
        end

        context 'when the integration row already matches the saved availability' do
          let(:synced_group) { create(:group, :public) }
          let!(:synced_integration) { create(:amazon_q_integration, instance: false, group: synced_group) }
          let(:params) { { description: 'Updated description', amazon_q_auto_review_enabled: false } }

          it 'does not write the row or propagate' do
            expect(PropagateIntegrationWorker).not_to receive(:perform_async)

            expect { update_group(synced_group, user, params) }.not_to change { synced_integration.reload.updated_at }
          end
        end

        context 'when amazon_q_auto_review_enabled is nil' do
          let(:params) { { duo_availability: 'default_on', amazon_q_auto_review_enabled: nil } }

          it 'does not update auto_review_enabled setting' do
            expect { update_group(group, user, params) }.not_to change {
              group.amazon_q_integration.reload.auto_review_enabled
            }
          end
        end

        context 'when duo_availability is always_on' do
          let(:params) { { duo_availability: 'always_on' } }

          before do
            integration.update!(availability: 'default_off')
          end

          it 'maps always_on to default_on and propagates the integration' do
            expect(PropagateIntegrationWorker).to receive(:perform_async).with(integration.id)
            expect { update_group(group, user, params) }.to change {
              group.amazon_q_integration.reload.availability
            }.from('default_off').to('default_on')
          end
        end

        context 'when the group Duo availability is locked off without an admin lock' do
          let(:locked_group) { create(:group, :public) }
          let!(:locked_integration) { create(:amazon_q_integration, instance: false, group: locked_group) }

          before do
            locked_group.namespace_settings.update!(duo_features_enabled: false, lock_duo_features_enabled: true)
          end

          it 'syncs the stale default_on integration row instead of enabling auto review' do
            expect(PropagateIntegrationWorker).to receive(:perform_async).with(locked_integration.id)

            expect(update_group(locked_group, user, { amazon_q_auto_review_enabled: true })).to be_truthy

            expect(locked_integration.reload).to have_attributes(auto_review_enabled: false, availability: 'never_on')
          end

          it 'enables auto review when the same request moves never_on to default_on' do
            params = { duo_availability: 'default_on', amazon_q_auto_review_enabled: true }

            expect(update_group(locked_group, user, params)).to be_truthy
            expect(locked_integration.reload).to have_attributes(auto_review_enabled: true, availability: 'default_on')
          end
        end
      end
    end

    context 'for duo workflow group authorization' do
      before do
        allow(::Ai::DuoWorkflow).to receive(:connected?).and_return(duo_workflow_connected)
        Ai::Setting.for_organization(group.organization)
          .update!(duo_workflow_service_account_user_id: service_account.id)
      end

      where(:duo_availability, :duo_workflow_connected, :expected_result) do
        'never_on'    | true  | true
        'never_on'    | false | false
        'always_on'   | true  | false
        'always_on'   | false | false
        'default_off' | true  | false
        'default_off' | false | false
      end

      with_them do
        let(:params) { { duo_availability: duo_availability } }

        it 'calls the service when conditions are met' do
          if expected_result
            expect_next_instance_of(::Ai::ServiceAccountMemberRemoveService, user, group, service_account) do |service|
              expect(service).to receive(:execute)
            end
          else
            expect(::Ai::ServiceAccountMemberRemoveService).not_to receive(:new)
          end

          update_group(group, user, params)
        end
      end
    end
  end

  context 'when ai settings change', :saas do
    before do
      allow(Gitlab).to receive(:com?).and_return(true)
      stub_ee_application_setting(should_check_namespace_plan: true)
      stub_licensed_features(ai_features: true)
      group.add_owner(user)
    end

    context 'when experiment_features_enabled changes' do
      let(:params) { { experiment_features_enabled: true } }

      it 'publishes an event after successful update' do
        expect do
          update_group(group, user, params)
        end.to publish_event(::NamespaceSettings::AiRelatedSettingsChangedEvent)
          .with(group_id: group.id)
      end

      context 'when update fails' do
        before do
          allow(group).to receive(:save).and_return(false)
        end

        it 'does not publish an event' do
          expect do
            update_group(group, user, params)
          end.not_to publish_event(::NamespaceSettings::AiRelatedSettingsChangedEvent)
        end
      end
    end

    context 'when experiment_features setting does not change' do
      let(:params) { { experiment_features_enabled: false } }

      before do
        group.namespace_settings.update!(experiment_features_enabled: false)
      end

      it 'does not publish an event' do
        expect do
          update_group(group, user, params)
        end.not_to publish_event(::NamespaceSettings::AiRelatedSettingsChangedEvent)
      end
    end
  end

  context 'when ai_settings_attributes are submitted', :freeze_time do
    include_context 'with AI features licensed'

    let(:now) { Time.current.iso8601 }

    before do
      group.add_owner(user)
    end

    it 'stamps configured_at for each tracked setting present in the params' do
      update_group(group, user, ai_settings_attributes: { duo_workflow_mcp_enabled: true, web_search_enabled: true })

      expect(group.ai_settings.reload.configured_at).to eq(
        'duo_workflow_mcp_enabled' => now, 'web_search_enabled' => now
      )
    end

    it 'stamps configured_at for duo_workflow_file_attachments_enabled' do
      stub_saas_features(gitlab_com_subscriptions: true)

      update_group(group, user, ai_settings_attributes: { duo_workflow_file_attachments_enabled: true })

      expect(group.ai_settings.reload).to have_attributes(
        duo_workflow_file_attachments_enabled: true,
        configured_at: { 'duo_workflow_file_attachments_enabled' => now }
      )
    end

    it 'drops duo_workflow_file_attachments_enabled outside GitLab.com, where the instance setting applies' do
      stub_saas_features(gitlab_com_subscriptions: false)

      update_group(group, user, ai_settings_attributes: { duo_workflow_file_attachments_enabled: false })

      expect(group.ai_settings.reload).to have_attributes(
        duo_workflow_file_attachments_enabled: true,
        configured_at: {}
      )
    end

    it 'stamps when the submitted value equals the current default' do
      expect(group.duo_workflow_mcp_enabled).to be(false)

      update_group(group, user, ai_settings_attributes: { duo_workflow_mcp_enabled: false })

      expect(group.ai_settings.reload.configured_at).to eq('duo_workflow_mcp_enabled' => now)
    end

    it 'preserves existing stamps for settings absent from the params' do
      earlier = 1.day.ago.iso8601
      group.ai_settings.update!(configured_at: { 'web_search_enabled' => earlier })

      update_group(group, user, ai_settings_attributes: { duo_workflow_mcp_enabled: true })

      expect(group.ai_settings.reload.configured_at).to eq(
        'web_search_enabled' => earlier, 'duo_workflow_mcp_enabled' => now
      )
    end

    it 'does not stamp when only untracked ai settings are submitted' do
      update_group(group, user, ai_settings_attributes: { duo_agent_platform_enabled: false })

      expect(group.ai_settings.reload.configured_at).to eq({})
    end

    it 'does not stamp when ai_settings_attributes are not submitted' do
      update_group(group, user, name: 'renamed')

      expect(group.ai_settings.configured_at).to eq({})
    end
  end

  context 'when mcp server settings change', :saas do
    before do
      allow(Gitlab).to receive(:com?).and_return(true)
      stub_ee_application_setting(should_check_namespace_plan: true)
      group.add_owner(user)
    end

    context 'when mcp_server_enabled changes' do
      let(:params) { { mcp_server_enabled: true } }

      before do
        group.namespace_settings.update!(mcp_server_enabled: false)
        group.reload
      end

      it 'publishes an event after successful update' do
        expect do
          update_group(group, user, params)
        end.to publish_event(::Mcp::ServerSettingsChangedEvent)
          .with(group_id: group.id)
      end

      it 'enqueues the cache reset worker only after the surrounding transaction commits' do
        expect do
          ApplicationRecord.transaction { update_group(group, user, params) }
        end.to change { ::Mcp::NamespaceAccessCacheResetWorker.jobs.size }.by(1)
      end

      it 'does not publish the AI-related settings event' do
        expect do
          update_group(group, user, params)
        end.not_to publish_event(::NamespaceSettings::AiRelatedSettingsChangedEvent)
      end

      it 'tracks the setting change with value 1' do
        group.namespace_settings.update!(mcp_server_enabled: false)

        expect { update_group(group.reload, user, params) }
          .to trigger_internal_events('mcp_server_setting_changed')
          .with(user: user, namespace: group, additional_properties: { value: 1 })
      end

      context 'when mcp_server_enabled changes to false' do
        let(:params) { { mcp_server_enabled: false } }

        before do
          group.namespace_settings.update!(mcp_server_enabled: true)
        end

        it 'tracks the setting change with value 0' do
          expect { update_group(group.reload, user, params) }
            .to trigger_internal_events('mcp_server_setting_changed')
            .with(user: user, namespace: group, additional_properties: { value: 0 })
        end
      end

      context 'when update fails' do
        before do
          allow(group).to receive(:save).and_return(false)
        end

        it 'does not publish an event' do
          expect do
            update_group(group, user, params)
          end.not_to publish_event(::Mcp::ServerSettingsChangedEvent)
        end

        it 'does not track the setting change' do
          expect { update_group(group, user, params) }
            .not_to trigger_internal_events('mcp_server_setting_changed')
        end
      end
    end

    context 'when mcp_server_enabled does not change' do
      let(:params) { { mcp_server_enabled: false } }

      before do
        group.namespace_settings.update!(mcp_server_enabled: false)
        group.reload
      end

      it 'does not publish an event' do
        expect do
          update_group(group, user, params)
        end.not_to publish_event(::Mcp::ServerSettingsChangedEvent)
      end

      it 'does not track the setting change' do
        expect { update_group(group, user, params) }
          .not_to trigger_internal_events('mcp_server_setting_changed')
      end
    end

    context 'when mcp_server_enabled changes from nil to false' do
      let(:params) { { mcp_server_enabled: false } }

      before do
        group.namespace_settings.update_column(:mcp_server_enabled, nil)
      end

      it 'does not track the setting change' do
        expect { update_group(group.reload, user, params) }
          .not_to trigger_internal_events('mcp_server_setting_changed')
      end
    end
  end

  context 'with auto_model_routing_enabled' do
    include_context 'with AI features licensed'

    before do
      stub_saas_features(gitlab_com_subscriptions: true)
      group.add_owner(user)
    end

    it 'saves an explicit value' do
      update_group(group, user, ai_settings_attributes: { auto_model_routing_enabled: false })

      expect(group.ai_settings.reload.auto_model_routing_enabled).to be(false)
    end

    context 'when Feature preview is turned on' do
      using RSpec::Parameterized::TableSyntax

      let(:params) { { experiment_features_enabled: true } }

      where(:stored_value, :submitted_value, :expected_value) do
        nil   | nil   | true
        false | nil   | false
        true  | nil   | true
        nil   | false | false
      end

      with_them do
        before do
          group.ai_settings.update!(auto_model_routing_enabled: stored_value) unless stored_value.nil?
          group.reload
        end

        it 'sets Auto on only when it was never set' do
          ai_params = { auto_model_routing_enabled: submitted_value }.compact
          params[:ai_settings_attributes] = ai_params if ai_params.any?

          update_group(group, user, params)

          expect(group.ai_settings.reload.auto_model_routing_enabled).to be(expected_value)
        end
      end

      it 'keeps the audit event for another AI setting changed in the same save' do
        stub_licensed_features(extended_audit_events: true)

        update_group(group, user, params.merge(ai_settings_attributes: { web_search_enabled: true }))

        event_names = AuditEvents::GroupAuditEvent.where(group_id: group.id).map { |e| e.details[:event_name] }
        expect(group.reload.ai_settings.auto_model_routing_enabled).to be(true)
        expect(event_names).to include('web_search_enabled_updated')
      end

      context 'when outside GitLab.com, where the instance setting applies' do
        before do
          stub_saas_features(gitlab_com_subscriptions: false)
        end

        it 'does not set Auto' do
          update_group(group, user, params)

          expect(group.reload.ai_settings.auto_model_routing_enabled).to be_nil
        end
      end
    end

    context 'when Feature preview was already on' do
      before do
        group.namespace_settings.update!(experiment_features_enabled: true)
        group.reload
      end

      it 'does not set Auto' do
        update_group(group, user, experiment_features_enabled: true)

        expect(group.reload.ai_settings.auto_model_routing_enabled).to be_nil
      end

      it 'keeps the stored value when Feature preview is turned off' do
        group.ai_settings.update!(auto_model_routing_enabled: true)

        update_group(group.reload, user, experiment_features_enabled: false)

        expect(group.ai_settings.reload.auto_model_routing_enabled).to be(true)
      end
    end

    it 'drops the setting outside GitLab.com, where the instance setting applies' do
      stub_saas_features(gitlab_com_subscriptions: false)

      update_group(group, user, ai_settings_attributes: { auto_model_routing_enabled: true })

      expect(group.reload.ai_settings.auto_model_routing_enabled).to be_nil
    end

    context 'when duo_developer_model_routing is disabled' do
      before do
        stub_feature_flags(duo_developer_model_routing: false)
      end

      it 'ignores an explicit value' do
        update_group(group, user, ai_settings_attributes: { auto_model_routing_enabled: true })

        expect(group.reload.ai_settings.auto_model_routing_enabled).to be_nil
      end

      it 'does not set Auto when Feature preview is turned on' do
        update_group(group, user, experiment_features_enabled: true)

        expect(group.reload.ai_settings.auto_model_routing_enabled).to be_nil
      end
    end

    describe 'tracking' do
      let(:event) { 'auto_model_routing_setting_changed' }
      let(:metric_prefix) { 'redis_hll_counters.count_distinct_namespace_id_from_auto_model_routing_setting_changed' }

      it 'tracks turning Auto off when it was never set' do
        expect { update_group(group, user, ai_settings_attributes: { auto_model_routing_enabled: false }) }
          .to trigger_internal_events(event)
          .with(user: user, namespace: group,
            additional_properties: { label: 'group', property: 'explicit', value: 0 })
          .and increment_usage_metrics(
            "#{metric_prefix}_to_off_monthly",
            "#{metric_prefix}_to_off_weekly"
          )
      end

      it 'tracks turning Auto on' do
        group.ai_settings.update!(auto_model_routing_enabled: false)

        expect { update_group(group.reload, user, ai_settings_attributes: { auto_model_routing_enabled: true }) }
          .to trigger_internal_events(event)
          .with(user: user, namespace: group,
            additional_properties: { label: 'group', property: 'explicit', value: 1 })
      end

      it 'tracks the value set when Feature preview is turned on' do
        expect { update_group(group, user, experiment_features_enabled: true) }
          .to trigger_internal_events(event)
          .with(user: user, namespace: group,
            additional_properties: { label: 'group', property: 'default_on_feature_preview', value: 1 })
          .and increment_usage_metrics(
            "#{metric_prefix}_to_default_on_monthly",
            "#{metric_prefix}_to_default_on_weekly"
          )
      end

      it 'tracks Auto turned off in the same save that turns Feature preview on as explicit' do
        expect do
          update_group(group, user,
            experiment_features_enabled: true, ai_settings_attributes: { auto_model_routing_enabled: false })
        end.to trigger_internal_events(event)
          .with(user: user, namespace: group,
            additional_properties: { label: 'group', property: 'explicit', value: 0 })
      end

      it 'does not track when the value is unchanged' do
        group.ai_settings.update!(auto_model_routing_enabled: true)

        expect { update_group(group.reload, user, ai_settings_attributes: { auto_model_routing_enabled: true }) }
          .not_to trigger_internal_events(event)
      end

      it 'does not track when Feature preview is turned on and Auto was set before' do
        group.ai_settings.update!(auto_model_routing_enabled: false)

        expect { update_group(group.reload, user, experiment_features_enabled: true) }
          .not_to trigger_internal_events(event)
      end

      it 'does not track when the update fails' do
        allow(group).to receive(:save).and_return(false)

        expect { update_group(group, user, ai_settings_attributes: { auto_model_routing_enabled: true }) }
          .not_to trigger_internal_events(event)
      end

      it 'does not track a subgroup change' do
        subgroup = create(:group, parent: group)

        expect { update_group(subgroup, user, ai_settings_attributes: { auto_model_routing_enabled: true }) }
          .not_to trigger_internal_events(event)
      end

      it 'does not track when duo_developer_model_routing is disabled' do
        stub_feature_flags(duo_developer_model_routing: false)

        expect { update_group(group, user, ai_settings_attributes: { auto_model_routing_enabled: true }) }
          .not_to trigger_internal_events(event)
      end
    end
  end

  context 'when require_sandbox changes' do
    include_context 'with AI features licensed'

    let(:params) { { ai_settings_attributes: { require_sandbox: true } } }

    before do
      group.add_owner(user)
      group.ai_settings.update!(require_sandbox: false)
      group.reload
    end

    it 'tracks turning the setting on with value 1' do
      expect { update_group(group, user, params) }
        .to trigger_internal_events('require_sandbox_setting_changed')
        .with(user: user, namespace: group, additional_properties: { label: 'group', value: 1 })
        .and increment_usage_metrics(
          'counts.count_total_require_sandbox_setting_changed_monthly',
          'counts.count_total_require_sandbox_setting_changed_weekly',
          'counts.count_total_require_sandbox_setting_changed_to_on_monthly',
          'counts.count_total_require_sandbox_setting_changed_to_on_weekly'
        )
    end

    context 'when the setting is turned off' do
      let(:params) { { ai_settings_attributes: { require_sandbox: false } } }

      before do
        group.ai_settings.update!(require_sandbox: true)
        group.reload
      end

      it 'tracks the change with value 0' do
        expect { update_group(group, user, params) }
          .to trigger_internal_events('require_sandbox_setting_changed')
          .with(user: user, namespace: group, additional_properties: { label: 'group', value: 0 })
          .and increment_usage_metrics(
            'counts.count_total_require_sandbox_setting_changed_monthly',
            'counts.count_total_require_sandbox_setting_changed_weekly'
          )
      end
    end

    context 'when the setting is unchanged' do
      let(:params) { { ai_settings_attributes: { require_sandbox: false } } }

      it 'does not track the change' do
        expect { update_group(group, user, params) }
          .not_to trigger_internal_events('require_sandbox_setting_changed')
      end
    end

    context 'when the update fails' do
      before do
        allow(group).to receive(:save).and_return(false)
      end

      it 'does not track the change' do
        expect { update_group(group, user, params) }
          .not_to trigger_internal_events('require_sandbox_setting_changed')
      end
    end

    context 'when the group is a subgroup' do
      let(:subgroup) { create(:group, parent: group) }

      it 'does not track the change' do
        expect { update_group(subgroup, user, params) }
          .not_to trigger_internal_events('require_sandbox_setting_changed')
      end
    end
  end

  context 'when updating web_based_commit_signing_enabled' do
    let(:service) do
      described_class.new(group, user, web_based_commit_signing_enabled: web_based_commit_signing_enabled)
    end

    let(:repositories_web_based_commit_signing) { true }
    let(:web_based_commit_signing_enabled) { true }

    before do
      stub_saas_features(repositories_web_based_commit_signing: repositories_web_based_commit_signing)
      group.add_owner(user)
    end

    shared_examples_for 'enqueues job' do
      it 'enqueues a job' do
        expect(Namespaces::CascadeWebBasedCommitSigningEnabledWorker).to receive(:perform_async).with(group.id)
        service.execute
      end
    end

    shared_examples_for 'does not enqueue job' do
      it 'does not enqueue a job' do
        expect(Namespaces::CascadeWebBasedCommitSigningEnabledWorker).not_to receive(:perform_async).with(group.id)
        service.execute
      end
    end

    shared_examples_for 'ignoring web_based_commit_signing_enabled' do
      it 'deletes the parameter' do
        expect(::NamespaceSettings::AssignAttributesService).to receive(:new).with(
          user,
          group,
          hash_not_including(:web_based_commit_signing_enabled)
        ).twice.and_call_original

        service.execute
      end

      it_behaves_like 'does not enqueue job'
    end

    context 'when the repositories_web_based_commit_signing feature is not available' do
      let(:repositories_web_based_commit_signing) { false }

      it_behaves_like 'ignoring web_based_commit_signing_enabled'
    end

    context 'when enabling web_based_commit_signing_enabled' do
      it_behaves_like 'enqueues job'

      context 'and already enabled' do
        before do
          group.namespace_settings.update!(web_based_commit_signing_enabled: true)
          group.reload
        end

        it_behaves_like 'does not enqueue job'
      end
    end

    context 'when disabling web_based_commit_signing_enabled' do
      let(:web_based_commit_signing_enabled) { false }

      it_behaves_like 'enqueues job'

      context 'and already disabled' do
        before do
          group.namespace_settings.update!(web_based_commit_signing_enabled: false)
          group.reload
        end

        it_behaves_like 'does not enqueue job'
      end
    end
  end

  context 'when updating dependency_firewall_enabled', :saas_dependency_firewall do
    before do
      stub_licensed_features(dependency_firewall: true)
      group.add_owner(user)
    end

    it 'persists the setting to namespace_settings' do
      described_class.new(group, user, dependency_firewall_enabled: true).execute

      expect(group.namespace_settings.reload.dependency_firewall_enabled).to be(true)
    end
  end

  context 'when updating built_in_project_templates_enabled' do
    let(:execute) do
      described_class.new(group, user, built_in_project_templates_enabled: built_in_project_templates_enabled).execute
    end

    let(:built_in_project_templates_enabled) { false }

    before do
      stub_licensed_features(built_in_project_templates_enabled: true)
      group.add_owner(user)
    end

    shared_examples_for 'enqueues built_in_project_templates_enabled job' do
      it 'enqueues a job' do
        expect(Namespaces::CascadeBuiltInProjectTemplatesEnabledWorker).to receive(:perform_async)
          .with(group.id, built_in_project_templates_enabled)

        execute
      end
    end

    shared_examples_for 'does not enqueue built_in_project_templates_enabled job' do
      it 'does not enqueue a job' do
        expect(Namespaces::CascadeBuiltInProjectTemplatesEnabledWorker).not_to receive(:perform_async)

        execute
      end
    end

    context 'when disabling built_in_project_templates_enabled' do
      it_behaves_like 'enqueues built_in_project_templates_enabled job'

      context 'and already disabled' do
        before do
          group.namespace_settings.update!(built_in_project_templates_enabled: false)
          group.reload
        end

        it_behaves_like 'does not enqueue built_in_project_templates_enabled job'
      end
    end

    context 'when enabling built_in_project_templates_enabled' do
      let(:built_in_project_templates_enabled) { true }

      before do
        group.namespace_settings.update!(built_in_project_templates_enabled: false)
        group.reload
      end

      it_behaves_like 'enqueues built_in_project_templates_enabled job'

      context 'and already enabled' do
        before do
          group.namespace_settings.update!(built_in_project_templates_enabled: true)
          group.reload
        end

        it_behaves_like 'does not enqueue built_in_project_templates_enabled job'
      end
    end
  end

  context 'remove_dormant_members feature handling' do
    shared_examples 'does not schedule worker' do |worker|
      it "does not schedule #{worker} worker" do
        expect(worker).not_to receive(:perform_with_capacity)

        update_group(group.reload, user, params)
      end
    end

    context 'when remove_dormant_members feature changes' do
      context 'when remove_dormant_members feature is initially disabled and is enabled in the params' do
        let(:params) { { remove_dormant_members: true } }
        let(:worker) { Namespaces::RemoveDormantMembersWorker }

        it 'schedules Namespaces::RemoveDormantMembersWorker workers' do
          expect(worker).to receive(:perform_with_capacity).once

          update_group(group, user, params)
        end
      end

      context 'when remove_dormant_members feature is initially disabled and the update to enable it fails' do
        let(:params) { { remove_dormant_members: true } }

        before do
          allow(group).to receive(:save).and_return(false)
        end

        it_behaves_like 'does not schedule worker', Namespaces::RemoveDormantMembersWorker
      end

      context 'when remove_dormant_members feature is initially enabled and is disabled in the params' do
        let(:params) { { remove_dormant_members: false } }

        before do
          group.namespace_settings.update!(remove_dormant_members: true)
        end

        it_behaves_like 'does not schedule worker', Namespaces::RemoveDormantMembersWorker
      end
    end

    context 'when remove_dormant_members feature does not change' do
      context 'when remove_dormant_members setting is disabled and a value of false is passed for it in the params' do
        let(:params) { { remove_dormant_members: false } }

        it_behaves_like 'does not schedule worker', Namespaces::RemoveDormantMembersWorker
      end

      context 'when remove_dormant_members feature is initially disabled and another group setting is changed' do
        let(:params) { { experiment_features_enabled: true } }

        it_behaves_like 'does not schedule worker', Namespaces::RemoveDormantMembersWorker
      end

      context 'when remove_dormant_members feature is already enabled and another group setting is changed' do
        let(:params) { { experiment_features_enabled: true } }

        before do
          group.namespace_settings.update!(remove_dormant_members: true)
        end

        it_behaves_like 'does not schedule worker', Namespaces::RemoveDormantMembersWorker
      end

      context 'when the remove_dormant_members feature is already enabled and its param has a value of true' do
        let(:params) { { remove_dormant_members: true } }

        before do
          group.namespace_settings.update!(remove_dormant_members: true)
        end

        it_behaves_like 'does not schedule worker', Namespaces::RemoveDormantMembersWorker
      end
    end
  end

  context 'dependency_firewall_enabled tracking' do
    before do
      group.add_owner(user)
    end

    context 'when dependency_firewall_enabled changes to true' do
      let(:params) { { dependency_firewall_enabled: true } }

      it 'tracks event with value 1' do
        expect { update_group(group, user, params) }
          .to trigger_internal_events('dependency_firewall_setting_changed')
          .with(namespace: group,
            additional_properties: { value: 1 })
      end
    end

    context 'when dependency_firewall_enabled changes to false' do
      let(:params) { { dependency_firewall_enabled: false } }

      before do
        group.namespace_settings.update!(dependency_firewall_enabled: true)
      end

      it 'tracks event with value 0' do
        expect { update_group(group.reload, user, params) }
          .to trigger_internal_events('dependency_firewall_setting_changed')
          .with(namespace: group,
            additional_properties: { value: 0 })
      end
    end

    context 'when dependency_firewall_enabled does not change' do
      let(:params) { { experiment_features_enabled: true } }

      it 'does not track event' do
        expect { update_group(group, user, params) }
          .not_to trigger_internal_events('dependency_firewall_setting_changed')
      end
    end

    context 'when the save fails' do
      let(:params) { { dependency_firewall_enabled: true } }

      before do
        allow(group).to receive(:save).and_return(false)
      end

      it 'does not track event' do
        expect { update_group(group, user, params) }
          .not_to trigger_internal_events('dependency_firewall_setting_changed')
      end
    end
  end

  context 'dependency firewall enforcement periods', :freeze_time do
    let(:periods) { Security::DependencyFirewallEnforcementPeriod.where(namespace_id: group.id) }

    before do
      group.add_owner(user)
    end

    context 'when the setting is turned off' do
      before do
        group.namespace_settings.update!(dependency_firewall_enabled: true)
      end

      it 'closes the enforcing period and opens a monitoring one', :aggregate_failures, :sidekiq_inline do
        enforcing = create(:dependency_firewall_enforcement_period, namespace_id: group.id, started_at: 1.day.ago)

        update_group(group.reload, user, dependency_firewall_enabled: false)

        expect(enforcing.reload.ended_at).to eq(Time.current)
        expect(periods.find_by(ended_at: nil)).to have_attributes(
          state: 'monitoring', reason: 'toggle_off', started_at: Time.current, changed_by_id: user.id
        )
      end

      it 'opens a monitoring period when none exists yet', :sidekiq_inline do
        update_group(group.reload, user, dependency_firewall_enabled: false)

        expect(periods).to contain_exactly(have_attributes(state: 'monitoring', reason: 'toggle_off', ended_at: nil))
      end

      it 'leaves the period to the sync job instead of writing it in the request', :aggregate_failures do
        expect(update_group(group.reload, user, dependency_firewall_enabled: false)).to be(true)
        expect(periods).to be_empty

        Security::DependencyFirewall::EnforcementPeriods::SyncWorker.drain

        expect(periods).to contain_exactly(have_attributes(state: 'monitoring', changed_by_id: user.id))
      end

      context 'when dependency_firewall_monitor_mode is disabled' do
        before do
          stub_feature_flags(dependency_firewall_monitor_mode: false)
        end

        it 'records nothing', :sidekiq_inline do
          expect { update_group(group.reload, user, dependency_firewall_enabled: false) }
            .not_to change { periods.count }
        end
      end
    end

    context 'when the setting is turned on while monitoring' do
      it 'closes the monitoring period and opens an enforcing one', :aggregate_failures, :sidekiq_inline do
        monitoring = create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: group.id,
          started_at: 1.day.ago)

        update_group(group, user, dependency_firewall_enabled: true)

        expect(monitoring.reload.ended_at).to eq(Time.current)
        expect(periods.find_by(ended_at: nil)).to have_attributes(state: 'enforcing', reason: nil)
      end
    end

    context 'when the setting is saved unchanged' do
      it 'records nothing', :sidekiq_inline do
        expect { update_group(group, user, dependency_firewall_enabled: false) }.not_to change { periods.count }
      end
    end
  end

  context 'when updating the Duo Code Review level settings' do
    let(:params) do
      {
        duo_code_review_depth_allowed: true,
        duo_code_review_default_depth: 'standard'
      }
    end

    before do
      group.add_owner(user)
      allow(::Gitlab::Duo::CodeReview).to receive(:level_settings_available?).with(group).and_return(available)
    end

    context 'when the settings are available' do
      let(:available) { true }

      it 'updates the settings' do
        update_group(group, user, params)

        expect(group.namespace_settings.reload).to have_attributes(
          duo_code_review_depth_allowed: true,
          duo_code_review_default_depth: 'standard'
        )
      end

      it 'writes the changed default level to subgroups and projects' do
        expect(::Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async)
          .with(group.id, include('duo_code_review_default_depth'), user.id, {})

        update_group(group, user, params)
      end

      it 'tracks the new default level' do
        expect { update_group(group, user, params) }
          .to trigger_internal_events('duo_code_review_default_level_changed')
          .with(user: user, namespace: group, additional_properties: { label: 'standard', property: 'group' })
      end

      it 'does not track when the default level is unchanged' do
        group.namespace_settings.update!(duo_code_review_depth_allowed: true, duo_code_review_default_depth: 'standard')
        group.reload

        expect { update_group(group, user, params) }
          .not_to trigger_internal_events('duo_code_review_default_level_changed')
      end

      it 'tracks a change between two levels the group sets itself' do
        group.namespace_settings.update!(duo_code_review_depth_allowed: true, duo_code_review_default_depth: 'lite')
        group.reload

        expect { update_group(group, user, params) }
          .to trigger_internal_events('duo_code_review_default_level_changed')
          .with(user: user, namespace: group, additional_properties: { label: 'standard', property: 'group' })
      end

      it 'does not track when the group first saves the level it inherits' do
        expect { update_group(group, user, params.merge(duo_code_review_default_depth: 'lite')) }
          .not_to trigger_internal_events('duo_code_review_default_level_changed')
      end

      where(:param, :value) do
        %i[duo_code_review_depth_allowed duo_code_review_default_depth].product([nil, '', ' '])
      end

      with_them do
        it 'ignores a blank value', :aggregate_failures do
          group.namespace_settings.update!(
            duo_code_review_depth_allowed: true, duo_code_review_default_depth: 'standard'
          )
          group.reload

          expect(::Namespaces::CascadeDuoSettingsWorker).not_to receive(:perform_async)

          expect(update_group(group, user, { param => value })).to be_truthy
          expect(group.namespace_settings.reload).to have_attributes(
            duo_code_review_depth_allowed: true,
            duo_code_review_default_depth: 'standard'
          )
        end
      end

      context 'when the group is a subgroup' do
        let(:parent) { create(:group) }

        before do
          group.update!(parent: parent)
          parent.namespace_settings.update!(
            duo_code_review_depth_allowed: true, duo_code_review_default_depth: 'standard'
          )
        end

        it 'tracks a level that differs from the inherited one' do
          expect { update_group(group, user, params.merge(duo_code_review_default_depth: 'lite')) }
            .to trigger_internal_events('duo_code_review_default_level_changed')
            .with(user: user, namespace: group, additional_properties: { label: 'lite', property: 'group' })
        end
      end
    end

    context 'when the settings are not available' do
      let(:available) { false }

      it 'removes the parameters' do
        expect { update_group(group, user, params) }
          .not_to change { group.namespace_settings.reload.duo_code_review_default_depth }
      end
    end
  end

  context 'when updating auto_duo_code_review_enabled' do
    let(:params) { { auto_duo_code_review_enabled: true } }

    context 'when auto_duo_code_review_settings is not available' do
      let(:params) do
        { auto_duo_code_review_enabled: true, auto_duo_code_review_on_push_enabled: false }
      end

      before do
        allow(::Gitlab::Duo::CodeReview).to receive(:automatic_review_available?).with(group).and_return(false)
      end

      it 'removes both parameters' do
        expect { update_group(group, user, params) }
          .to not_change { group.namespace_settings.reload.auto_duo_code_review_enabled }
          .and not_change { group.namespace_settings.reload.auto_duo_code_review_on_push_enabled }
      end
    end

    context 'when updating auto_duo_code_review_enabled' do
      let(:params) { { auto_duo_code_review_enabled: true } }

      context 'when auto_duo_code_review_settings is not available' do
        before do
          group.add_owner(user)
          allow(::Gitlab::Duo::CodeReview).to receive(:automatic_review_available?).with(group).and_return(false)
        end

        it 'removes the parameter' do
          expect { update_group(group, user, params) }
            .not_to change { group.namespace_settings.reload.auto_duo_code_review_enabled }
        end
      end

      context 'when auto_duo_code_review_settings is available' do
        before do
          allow(::Gitlab::Duo::CodeReview).to receive(:automatic_review_available?).and_return(true)
        end

        it_behaves_like 'when updating duo settings', :auto_duo_code_review_enabled, true
      end
    end
  end

  context 'when updating duo_namespace_access_rules', :saas do
    include_context 'with AI features licensed'

    let(:through_namespace_a) { create(:group, parent: group) }
    let(:through_namespace_b) { create(:group, parent: group) }

    let(:rules) do
      [
        { through_namespace: { id: through_namespace_a.id }, features: ['duo_classic'] },
        { through_namespace: { id: through_namespace_b.id }, features: ['duo_agent_platform'] }
      ]
    end

    let(:params) { { duo_namespace_access_rules: rules } }

    before do
      group.add_owner(user)
    end

    context 'when rules are valid' do
      it 'creates namespace feature access rules' do
        expect { update_group(group, user, params) }
          .to change { group.ai_feature_rules.count }.from(0).to(2)
      end

      context 'when more than 2 through_namespaces are provided' do
        let(:through_namespace_c) { create(:group, parent: group) }
        let(:through_namespace_d) { create(:group, parent: group) }

        it 'does not cause N+1 queries when adding more namespaces' do
          three_ns_params = {
            duo_namespace_access_rules: [
              { through_namespace: { id: through_namespace_a.id }, features: ['duo_classic'] },
              { through_namespace: { id: through_namespace_b.id }, features: ['duo_classic'] },
              { through_namespace: { id: through_namespace_c.id }, features: ['duo_classic'] }
            ]
          }

          control = ActiveRecord::QueryRecorder.new { update_group(group, user, three_ns_params) }

          four_ns_params = {
            duo_namespace_access_rules: [
              { through_namespace: { id: through_namespace_a.id }, features: ['duo_classic'] },
              { through_namespace: { id: through_namespace_b.id }, features: ['duo_classic'] },
              { through_namespace: { id: through_namespace_c.id }, features: ['duo_classic'] },
              { through_namespace: { id: through_namespace_d.id }, features: ['duo_classic'] }
            ]
          }

          expect { update_group(group, user, four_ns_params) }.not_to exceed_query_limit(control)
        end
      end

      it 'deletes existing feature access rules and creates new ones' do
        existing_rule = create(:ai_namespace_feature_access_rules,
          through_namespace: through_namespace_a,
          root_namespace: group
        )

        expect { update_group(group, user, params) }
          .to change { group.ai_feature_rules.count }.from(1).to(2)
        expect { existing_rule.reload }.to raise_error(ActiveRecord::RecordNotFound)
      end

      it 'audits the update' do
        expect(::Ai::FeatureAccessRuleAuditor).to receive(:new).with(
          current_user: user,
          rules: rules,
          scope: group
        ).and_call_original

        update_group(group, user, params)
      end

      context 'when the submitted rules equal the stored rules' do
        before do
          create(:ai_namespace_feature_access_rules, :duo_classic,
            root_namespace: group, through_namespace: through_namespace_a)
          create(:ai_namespace_feature_access_rules, :duo_agent_platform,
            root_namespace: group, through_namespace: through_namespace_b)
        end

        it 'succeeds and keeps the stored rows' do
          stored_ids = group.ai_feature_rules.pluck(:id)

          expect(update_group(group, user, params)).to be true
          expect(group.reload.ai_feature_rules.pluck(:id)).to match_array(stored_ids)
        end

        it 'does not rewrite the rules' do
          expect(group).not_to receive(:ai_feature_rules=)

          update_group(group, user, params)
        end

        it 'does not create an audit event' do
          expect(::Ai::FeatureAccessRuleAuditor).not_to receive(:new)

          update_group(group, user, params)
        end

        context 'when the entries arrive in a different order' do
          let(:params) { { duo_namespace_access_rules: rules.reverse } }

          it 'does not create an audit event' do
            expect(::Ai::FeatureAccessRuleAuditor).not_to receive(:new)

            update_group(group, user, params)
          end
        end
      end

      context 'when duo_namespace_access_rules is empty' do
        let(:rules) { [] }

        it 'deletes existing access rules' do
          create(:ai_namespace_feature_access_rules,
            through_namespace: through_namespace_a,
            root_namespace: group
          )

          expect { update_group(group, user, params) }
            .to change { group.ai_feature_rules.count }.from(1).to(0)
        end

        it 'audits the update' do
          create(:ai_namespace_feature_access_rules,
            through_namespace: through_namespace_a,
            root_namespace: group
          )

          expect(::Ai::FeatureAccessRuleAuditor).to receive(:new).with(
            current_user: user,
            rules: rules,
            scope: group
          ).and_call_original

          update_group(group, user, params)
        end

        context 'when no rules are stored' do
          it 'does not create an audit event' do
            expect(::Ai::FeatureAccessRuleAuditor).not_to receive(:new)

            update_group(group, user, params)
          end
        end
      end
    end

    context 'when not on SaaS' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        create(:ai_namespace_feature_access_rules, :duo_classic,
          root_namespace: group, through_namespace: through_namespace_a)
        create(:ai_namespace_feature_access_rules, :duo_agent_platform,
          root_namespace: group, through_namespace: through_namespace_b)
      end

      it 'keeps the previous behaviour: no rewrite and the audit is still written' do
        expect(::Ai::FeatureAccessRuleAuditor).to receive(:new).and_call_original

        expect { update_group(group, user, params) }.not_to change { group.ai_feature_rules.pluck(:id).sort }
      end
    end

    context 'when rules are invalid' do
      let(:rules) do
        [
          { through_namespace: { id: through_namespace_a.id }, features: ['invalid_entity'] }
        ]
      end

      it 'adds errors to the group' do
        result = update_group(group, user, params)

        expect(result).to be false
        expect(group.ai_feature_rules).to be_empty
      end

      it 'keeps the existing rules' do
        existing_rule = create(:ai_namespace_feature_access_rules,
          through_namespace: through_namespace_a,
          root_namespace: group
        )

        result = update_group(group, user, params)

        expect(result).to be false
        expect(group.ai_feature_rules.reload).to contain_exactly(existing_rule)
      end

      it 'does not widen access for a user outside the allowed subgroup', :aggregate_failures do
        create(:ai_namespace_feature_access_rules, :duo_agent_platform,
          through_namespace: through_namespace_a,
          root_namespace: group
        )
        outsider = create(:user)
        group.add_developer(outsider)

        expect(::Ai::UserAuthorizer.for(outsider).allowed_to_use_through_namespace?(:duo_agent_platform, group))
          .to be false

        expect(update_group(group, user, params)).to be false

        expect(::Ai::UserAuthorizer.for(outsider).allowed_to_use_through_namespace?(:duo_agent_platform, group))
          .to be false
      end

      it 'does not create an audit event' do
        expect(::Ai::FeatureAccessRuleAuditor).not_to receive(:new)

        update_group(group, user, params)
      end
    end

    context 'when the user lacks admin_namespace permission on a through_namespace' do
      let(:unauthorized_namespace) { create(:group) }
      let(:rules) do
        [{ through_namespace: { id: unauthorized_namespace.id }, features: ['duo_classic'] }]
      end

      it 'raises Gitlab::Access::AccessDeniedError' do
        expect { update_group(group, user, params) }.to raise_error(Gitlab::Access::AccessDeniedError)
      end

      it 'does not create any access rules' do
        expect { update_group(group, user, params) }
          .to raise_error(Gitlab::Access::AccessDeniedError)
          .and not_change { group.ai_feature_rules.count }
      end

      it 'keeps the existing rules' do
        existing_rule = create(:ai_namespace_feature_access_rules,
          through_namespace: through_namespace_a,
          root_namespace: group
        )

        expect { update_group(group, user, params) }.to raise_error(Gitlab::Access::AccessDeniedError)
        expect(group.ai_feature_rules.reload).to contain_exactly(existing_rule)
      end
    end

    context 'when the same namespace and feature pair is repeated' do
      let(:rules) do
        [{ through_namespace: { id: through_namespace_a.id }, features: %w[duo_classic duo_classic] }]
      end

      it 'raises and keeps the existing rules', :aggregate_failures do
        existing_rule = create(:ai_namespace_feature_access_rules,
          through_namespace: through_namespace_b,
          root_namespace: group
        )

        expect { update_group(group, user, params) }.to raise_error(ActiveRecord::RecordNotUnique)
        expect(group.ai_feature_rules.reload).to contain_exactly(existing_rule)
      end
    end

    context 'when a through_namespace does not exist' do
      let(:rules) do
        [{ through_namespace: { id: non_existing_record_id }, features: ['duo_classic'] }]
      end

      it 'silently drops the rule and does not create any access rules' do
        expect { update_group(group, user, params) }
          .not_to change { group.ai_feature_rules.count }
      end
    end

    context 'when saving AI feature rules with default rules (through_namespace is null)' do
      context 'with a single default rule' do
        let(:rules) do
          [{ through_namespace: nil, features: ['duo_classic'] }]
        end

        it 'persists the default rule to the database' do
          expect { update_group(group, user, params) }
            .to change { group.ai_feature_rules.count }.from(0).to(1)
        end

        it 'creates a rule with correct attributes and persists across reloads' do
          update_group(group, user, params)
          group.reload

          rule = group.ai_feature_rules.first
          expect(rule.through_namespace_id).to be_nil
          expect(rule.accessible_entity).to eq('duo_classic')
        end
      end

      context 'with default and group-based rules' do
        let(:rules) do
          [
            { through_namespace: { id: through_namespace_a.id }, features: ['duo_classic'] },
            { through_namespace: nil, features: ['duo_agent_platform'] }
          ]
        end

        it 'persists both rules with correct attributes' do
          expect { update_group(group, user, params) }
            .to change { group.ai_feature_rules.count }.from(0).to(2)

          group.reload
          default_rule = group.ai_feature_rules.find_by(through_namespace_id: nil)
          group_rule = group.ai_feature_rules.find_by(through_namespace_id: through_namespace_a.id)

          expect(default_rule.through_namespace_id).to be_nil
          expect(default_rule.accessible_entity).to eq('duo_agent_platform')
          expect(group_rule.through_namespace_id).to eq(through_namespace_a.id)
          expect(group_rule.accessible_entity).to eq('duo_classic')
        end
      end

      context 'when updating existing rules' do
        before do
          create(:ai_namespace_feature_access_rules,
            through_namespace: through_namespace_a,
            root_namespace: group,
            accessible_entity: 'duo_classic'
          )
        end

        let(:rules) do
          [
            { through_namespace: { id: through_namespace_a.id }, features: ['duo_classic'] },
            { through_namespace: nil, features: ['duo_agent_platform'] }
          ]
        end

        it 'adds default rule while keeping group-based rule' do
          expect { update_group(group, user, params) }
            .to change { group.ai_feature_rules.count }.from(1).to(2)

          group.reload
          expect(group.ai_feature_rules.where(through_namespace_id: nil).count).to eq(1)
          expect(group.ai_feature_rules.where(through_namespace_id: through_namespace_a.id).count).to eq(1)
        end
      end

      context 'when removing group-based rule but keeping default' do
        before do
          create(:ai_namespace_feature_access_rules,
            through_namespace: through_namespace_a,
            root_namespace: group,
            accessible_entity: 'duo_classic'
          )
          create(:ai_namespace_feature_access_rules,
            through_namespace: nil,
            root_namespace: group,
            accessible_entity: 'duo_agent_platform'
          )
        end

        let(:rules) do
          [{ through_namespace: nil, features: ['duo_agent_platform'] }]
        end

        it 'removes group-based rule but keeps default rule' do
          expect { update_group(group, user, params) }
            .to change { group.ai_feature_rules.count }.from(2).to(1)

          group.reload
          expect(group.ai_feature_rules.first.through_namespace_id).to be_nil
          expect(group.ai_feature_rules.first.accessible_entity).to eq('duo_agent_platform')
        end
      end

      context 'with multiple features for a default rule' do
        let(:rules) do
          [{ through_namespace: nil, features: %w[duo_classic duo_agent_platform] }]
        end

        it 'creates separate rules for each feature and persists them' do
          expect { update_group(group, user, params) }
            .to change { group.ai_feature_rules.count }.from(0).to(2)

          group.reload
          features = group.ai_feature_rules.pluck(:accessible_entity).sort
          expect(features).to eq(%w[duo_agent_platform duo_classic])
          expect(group.ai_feature_rules.where(through_namespace_id: nil).count).to eq(2)
        end
      end
    end
  end

  context 'when updating built_in_project_templates_enabled settings' do
    let(:params) { { built_in_project_templates_enabled: false, lock_built_in_project_templates_enabled: true } }

    before do
      stub_licensed_features(built_in_project_templates_enabled: true)
    end

    it 'updates built_in_project_templates_enabled' do
      expect { update_group(group, user, params) }.to change {
        group.namespace_settings.reload.built_in_project_templates_enabled
      }.from(true).to(false)
    end

    it 'updates lock_built_in_project_templates_enabled' do
      expect { update_group(group, user, params) }.to change {
        group.namespace_settings.reload.lock_built_in_project_templates_enabled
      }.from(false).to(true)
    end

    context 'when the feature is unlicensed' do
      before do
        stub_licensed_features(built_in_project_templates_enabled: false)
      end

      it 'does not update built_in_project_templates_enabled' do
        expect { update_group(group, user, params) }.not_to change {
          group.namespace_settings.reload.built_in_project_templates_enabled
        }.from(true)
      end

      it 'does not update lock_built_in_project_templates_enabled' do
        expect { update_group(group, user, params) }.not_to change {
          group.namespace_settings.reload.lock_built_in_project_templates_enabled
        }.from(false)
      end
    end
  end

  context 'when updating duo_template_project_id' do
    include_context 'with AI features licensed'

    let_it_be(:user) { create(:user) }
    let_it_be(:root_group) { create(:group, :public) }
    let_it_be(:subgroup) { create(:group, parent: root_group) }
    let_it_be(:project_in_group) { create(:project, group: root_group) }
    let_it_be(:other_group) { create(:group, :public) }
    let_it_be(:project_in_other_group) { create(:project, :public, group: other_group) }

    before_all do
      root_group.add_owner(user)
      other_group.add_owner(user)
      subgroup.add_owner(user)
    end

    before do
      root_group.errors.clear
    end

    context 'when group is a subgroup' do
      let_it_be(:project_in_subgroup) { create(:project, group: create(:group, parent: subgroup)) }

      before do
        subgroup.errors.clear
      end

      it 'sets a project from the subgroup or its descendants' do
        expect do
          update_group(subgroup, user, { duo_template_project_id: project_in_subgroup.id })
        end.to change {
          Namespaces::TemplateSetting.find_by(namespace_id: subgroup.id)&.duo_template_project_id
        }.from(nil).to(project_in_subgroup.id)
      end

      it 'adds an error for a project outside the subgroup', :aggregate_failures do
        result = update_group(subgroup, user, { duo_template_project_id: project_in_group.id })

        expect(result).to be_falsey
        expect(subgroup.errors[:namespace_template_setting]).to include(
          a_string_matching(/Duo template project does not belong to this group/)
        )
        expect(Namespaces::TemplateSetting.find_by(namespace_id: subgroup.id)).to be_nil
      end

      context 'when duo_template_project_id is nil' do
        it 'does not raise an error assigning unknown attribute to group' do
          expect do
            update_group(subgroup, user, { duo_template_project_id: nil })
          end.not_to raise_error
        end
      end
    end

    context 'when setting a Duo template project' do
      it 'sets duo_template_project_id on the namespace_template_setting' do
        expect do
          update_group(root_group, user, { duo_template_project_id: project_in_group.id })
        end.to change {
          root_group.reload.namespace_template_setting&.duo_template_project_id
        }.from(nil).to(project_in_group.id)
      end
    end

    context 'when resetting the Duo template project' do
      it 'clears duo_template_project_id' do
        root_group.create_namespace_template_setting!(duo_template_project_id: project_in_group.id)

        expect do
          update_group(root_group, user, { duo_template_project_id: nil })
        end.to change {
          root_group.reload.namespace_template_setting.duo_template_project_id
        }.from(project_in_group.id).to(nil)
      end
    end

    context 'when the project is not accessible to the user' do
      let_it_be(:private_project) { create(:project, :private) }

      it 'adds an error and does not save' do
        result = update_group(root_group, user, { duo_template_project_id: private_project.id })

        expect(result).to be_falsey
        expect(root_group.errors[:namespace_template_setting]).to include(
          a_string_matching(/Duo template project is invalid or not accessible/)
        )
      end
    end

    context 'when the project belongs to a different root namespace' do
      it 'adds an error and does not save' do
        result = update_group(root_group, user, { duo_template_project_id: project_in_other_group.id })

        expect(result).to be_falsey
        expect(root_group.errors[:namespace_template_setting]).to include(
          a_string_matching(/Duo template project does not belong to this group/)
        )
      end
    end

    context 'when duo_template_project_id is not in params' do
      it 'does not touch the namespace template setting' do
        expect do
          update_group(root_group, user, { duo_availability: 'default_on' })
        end.not_to change {
          root_group.reload.namespace_template_setting&.duo_template_project_id
        }
      end
    end

    context 'when the user does not have admin_group permission' do
      let_it_be(:maintainer) { create(:user) }

      before_all do
        root_group.add_maintainer(maintainer)
      end

      it 'silently ignores duo_template_project_id and does not update the setting' do
        expect do
          update_group(root_group, maintainer, { duo_template_project_id: project_in_group.id })
        end.not_to change {
          root_group.reload.namespace_template_setting&.duo_template_project_id
        }
      end
    end

    context 'when the value is unchanged' do
      before do
        root_group.create_namespace_template_setting!(duo_template_project_id: project_in_group.id)
      end

      it 'does not validate the project and does not add errors' do
        service = described_class.new(root_group, user, { duo_template_project_id: project_in_group.id })
        expect(service).not_to receive(:duo_template_project)

        result = service.execute

        expect(result).to be_truthy
        expect(root_group.errors[:namespace_template_setting]).to be_empty
      end
    end
  end

  describe '#handle_code_review_flow_consent_update', feature_category: :dap_code_review do
    using RSpec::Parameterized::TableSyntax

    include_context 'with AI features licensed'

    let(:root_group) { create(:group) }
    let(:user) { create(:user, owner_of: root_group) }

    subject(:execute) { update_group(root_group, user, params) }

    where(
      :has_duo_enterprise,
      :create_consent,
      :foundational_flows_in_params,
      :code_review_in_flows,
      :expected_action
    ) do
      # All give conditions satisfied
      true  | true  | true  | true  | :give
      # Consent param present but code review being disabled -> revoke takes effect
      true  | true  | true  | false | :revoke
      # Consent param present but foundational_flows not in params -> do nothing
      true  | true  | false | false | :nothing
      # No consent param, code review still in flows -> do nothing
      true  | false | true  | true  | :nothing
      # No consent param, code review being disabled -> revoke (just in case)
      true  | false | true  | false | :revoke
      # No consent param, no flows update -> do nothing
      true  | false | false | false | :nothing
      # No add-on, all other give conditions met -> revoke (no add-on always revokes)
      false | true  | true  | true  | :revoke
      # No add-on, no flows update -> nothing (early exit: not updating foundational flows)
      false | false | false | false | :nothing
    end

    with_them do
      let(:params) do
        {
          name: root_group.name
        }.tap do |p|
          p[:create_code_review_flow_consent] = true if create_consent

          if foundational_flows_in_params
            p[:enabled_foundational_flows] = code_review_in_flows ? ['code_review/v1'] : ['bug_triage/v1']
          end
        end
      end

      before do
        allow(root_group).to receive(:has_active_add_on_purchase?)
          .with([:duo_enterprise])
          .and_return(has_duo_enterprise)
      end

      case params[:expected_action]
      when :give
        it 'gives the consent if necessary' do
          execute
          expect(root_group.consented_to?(:code_review_flow_dap_routing)).to be(true)
        end
      when :revoke
        it 'revokes the consent if necessary' do
          execute
          expect(root_group.consented_to?(:code_review_flow_dap_routing)).to be(false)
        end
      when :nothing
        it 'does not change consents' do
          expect { execute }.not_to change { root_group.consented_to?(:code_review_flow_dap_routing) }
        end
      end
    end

    context 'when the group is a subgroup' do
      let(:top_level_group) { create(:group) }
      let(:subgroup) { create(:group, parent: top_level_group) }
      let(:subgroup_owner) { create(:user, owner_of: subgroup) }

      before do
        # The spec runs as self-managed, where the add-on belongs to the instance.
        create(:gitlab_subscription_add_on_purchase, :duo_enterprise, :self_managed)
      end

      def top_level_consent?
        ::Namespaces::Consent.exists?(namespace: top_level_group, feature_name: :code_review_flow_dap_routing)
      end

      def give_top_level_consent
        ::Namespaces::Consent.give!(
          namespace: top_level_group, feature_name: :code_review_flow_dap_routing, user: subgroup_owner
        )
      end

      it 'keeps the top-level consent when the subgroup saves an empty flow list' do
        give_top_level_consent

        update_group(subgroup, subgroup_owner, { name: subgroup.name, enabled_foundational_flows: [] })

        expect(top_level_consent?).to be(true)
      end

      it 'keeps the top-level consent when the subgroup saves a list without Code Review' do
        give_top_level_consent

        update_group(subgroup, subgroup_owner, { name: subgroup.name, enabled_foundational_flows: ['bug_triage/v1'] })

        expect(top_level_consent?).to be(true)
      end

      it 'does not give the top-level consent from a subgroup save' do
        update_group(
          subgroup, subgroup_owner,
          { name: subgroup.name, enabled_foundational_flows: ['code_review/v1'], create_code_review_flow_consent: true }
        )

        expect(top_level_consent?).to be(false)
      end
    end
  end

  context 'when updating #require_sha_for_merge with a custom role' do
    let_it_be(:group) { create(:group) }
    let_it_be(:user) { create(:user) }
    let_it_be(:member_role) { create(:member_role, :guest, :manage_merge_request_settings, namespace: group) }

    before do
      stub_licensed_features(custom_roles: true)
      create(:group_member, :guest, user: user, source: group, member_role: member_role)
    end

    it 'allows updating require_sha_for_merge' do
      expect { update_group(group, user, require_sha_for_merge: true) }
        .to change { group.reload.require_sha_for_merge }.to(true)
    end

    it 'allows updating lock_require_sha_for_merge' do
      expect { update_group(group, user, lock_require_sha_for_merge: true) }
        .to change { group.reload.lock_require_sha_for_merge }.to(true)
    end
  end

  context 'when disallowing more restrictive 2FA for subgroups' do
    let_it_be(:owner) { create(:user) }
    let_it_be_with_reload(:root_group) { create(:group) }
    let_it_be_with_reload(:minimal_access_user) { create(:user) }

    let_it_be(:subgroup) do
      create(:group, parent: root_group, require_two_factor_authentication: true, two_factor_grace_period: 23)
    end

    before_all do
      root_group.add_owner(owner)
      create(:group_member, :minimal_access, source: root_group, user: minimal_access_user)

      # The subgroup enforcement gives Minimal Access members of the root a 2FA
      # requirement; planted directly since the recalculating callbacks run
      # before the license stub is in place
      minimal_access_user.update!(require_two_factor_authentication_from_group: true, two_factor_grace_period: 23)
    end

    before do
      stub_licensed_features(minimal_access_role: true)
    end

    it 'clears the 2FA requirement for members of the root with the Minimal Access role', :sidekiq_inline do
      expect { update_group(root_group, owner, allow_mfa_for_subgroups: false) }
        .to change { minimal_access_user.reload.require_two_factor_authentication_from_group }
        .from(true).to(false)
    end
  end

  context 'when updating Duo settings' do
    let(:duo_params) do
      {
        duo_availability: 'never_on',
        duo_core_features_enabled: true,
        duo_foundational_flows_availability: false,
        enabled_foundational_flows: [],
        ai_settings_attributes: { ai_usage_data_collection_enabled: true }
      }
    end

    let(:stored_duo_settings) do
      -> {
        settings = group.reload.namespace_settings

        {
          duo_features_enabled: settings.duo_features_enabled,
          lock_duo_features_enabled: settings.lock_duo_features_enabled,
          duo_core_features_enabled: settings.duo_core_features_enabled,
          duo_foundational_flows_enabled: settings.duo_foundational_flows_enabled,
          lock_duo_foundational_flows_enabled: settings.lock_duo_foundational_flows_enabled,
          ai_usage_data_collection_enabled: group.ai_settings.ai_usage_data_collection_enabled
        }
      }
    end

    before do
      group.add_owner(user)
      group.namespace_settings.update!(
        duo_features_enabled: true, lock_duo_features_enabled: false, duo_core_features_enabled: false,
        duo_foundational_flows_enabled: true, lock_duo_foundational_flows_enabled: false
      )
    end

    context 'when the group has no licensed AI features' do
      before do
        stub_licensed_features(ai_features: false, ai_chat: false)
      end

      it 'ignores the Duo settings and saves the rest of the update' do
        expect(Namespaces::CascadeDuoSettingsWorker).not_to receive(:perform_async)

        expect { expect(update_group(group, user, duo_params.merge(name: 'Renamed'))).to be(true) }
          .to not_change(&stored_duo_settings)
          .and change { group.reload.name }.to('Renamed')
      end

      it 'does not check Duo access when no Duo settings are submitted' do
        expect(GitlabSubscriptions::Trials::DuoPro).not_to receive(:show_duo_usage_settings?)

        expect(update_group(group, user, name: 'Renamed')).to be(true)
      end
    end

    context 'when the group is on the free plan on GitLab.com', :saas do
      include_context 'with AI features licensed'

      let!(:group) { create(:group_with_plan, :public, plan: :free_plan).reload }

      before do
        stub_ee_application_setting(should_check_namespace_plan: true)
      end

      it 'ignores the Duo settings' do
        expect(Namespaces::CascadeDuoSettingsWorker).not_to receive(:perform_async)

        expect { update_group(group, user, duo_params) }.not_to change(&stored_duo_settings)
      end

      it 'ignores the Duo namespace access rules' do
        subgroup = create(:group, parent: group)
        rules = [{ through_namespace: { id: subgroup.id }, features: ['duo_classic'] }]

        expect { update_group(group, user, duo_namespace_access_rules: rules) }
          .not_to change { group.ai_feature_rules.count }
      end

      context 'when the group has GitLab Credits' do
        before do
          create(:gitlab_subscription_add_on_purchase, :gitlab_credits, namespace: group)
        end

        it 'saves the Duo settings' do
          expect { update_group(group, user, duo_params) }.to change(&stored_duo_settings)
        end
      end

      context 'when the group has a Duo Pro trial' do
        before do
          create(:gitlab_subscription_add_on_purchase, :duo_pro, :active_trial, namespace: group)
        end

        it 'saves the Duo settings' do
          expect { update_group(group, user, duo_params) }.to change(&stored_duo_settings)
        end

        it 'saves the Duo settings on a subgroup' do
          subgroup = create(:group, parent: group)
          subgroup.add_owner(user)

          expect { update_group(subgroup, user, duo_availability: 'never_on') }
            .to change { subgroup.reload.namespace_settings.lock_duo_features_enabled }.from(false).to(true)
        end
      end
    end

    context 'when the group has licensed AI features' do
      include_context 'with AI features licensed'

      it 'saves the Duo settings' do
        expect { update_group(group, user, duo_params) }
          .to change(&stored_duo_settings)
          .to(
            duo_features_enabled: false, lock_duo_features_enabled: true,
            duo_core_features_enabled: true, duo_foundational_flows_enabled: false,
            lock_duo_foundational_flows_enabled: true, ai_usage_data_collection_enabled: true
          )
      end
    end
  end

  def update_group(group, user, opts)
    Groups::UpdateService.new(group, user, opts).execute
  end
end
