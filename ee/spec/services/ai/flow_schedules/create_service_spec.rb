# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowSchedules::CreateService, feature_category: :dap_triggers do
  include_context 'with scheduled triggers available'

  let_it_be(:maintainer) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :in_group, maintainers: maintainer) }

  # `let_it_be` runs before the shared context turns the beta setting on, and a scheduled trigger needs it.
  let_it_be_with_reload(:flow_trigger) do
    RSpec::Mocks.with_temporary_scope do
      stub_application_setting(instance_level_ai_beta_features_enabled: true)
      create(:ai_flow_trigger, :autonomous, project: project)
    end
  end

  let_it_be(:subscription_purchase) { create(:gitlab_subscription_add_on_purchase, :duo_core, :self_managed) }

  let(:current_user) { maintainer }
  let(:params) do
    {
      description: 'Nightly schedule',
      cron: '0 21 * * *',
      cron_timezone: 'UTC',
      active: true
    }
  end

  let(:service) { described_class.new(flow_trigger: flow_trigger, current_user: current_user) }

  subject(:execute) { service.execute(params) }

  before do
    allow(::Gitlab::Llm::StageCheck).to receive(:available?).and_return(true)
    stub_ee_application_setting(duo_features_enabled: true)
    ::Ai::Setting.for_organization(project.organization).update!(duo_core_features_enabled: true)
  end

  describe '#execute' do
    context 'when the trigger does not run on a schedule' do
      let_it_be(:flow_trigger) { create(:ai_flow_trigger, project: project) }

      it 'refuses to create the schedule', :aggregate_failures do
        expect { execute }.not_to change { Ai::FlowSchedule.count }

        expect(execute).to be_error
        expect(execute.message).to eq('flow_trigger does not run on a schedule')
      end
    end

    it 'creates a flow schedule in the trigger project when scheduled triggers are enabled',
      :aggregate_failures do
      expect(project.duo_scheduled_triggers_enabled).to be(true)
      expect { execute }.to change { Ai::FlowSchedule.count }.by(1)

      expect(execute).to be_success

      schedule = execute.payload[:flow_schedule]
      expect(schedule).to have_attributes(
        description: 'Nightly schedule',
        cron: '0 21 * * *',
        cron_timezone: 'UTC',
        active: true,
        project_id: project.id,
        ai_flow_trigger_id: flow_trigger.id
      )
      expect(schedule.next_run_at).to be_present
    end

    context 'when the ai_flow_schedules feature flag is disabled for the project' do
      before do
        stub_feature_flags(ai_flow_schedules: false)
      end

      it 'returns a forbidden error and creates nothing' do
        expect { execute }.not_to change { Ai::FlowSchedule.count }

        expect(execute).to be_error
        expect(execute.http_status).to eq(:forbidden)
        expect(execute.message).to eq('Flow schedules are not available')
      end
    end

    context 'when the user cannot manage flow schedules' do
      let(:current_user) { create(:user, developer_of: project) }

      it 'returns a forbidden error and creates nothing' do
        expect { execute }.not_to change { Ai::FlowSchedule.count }

        expect(execute).to be_error
        expect(execute.http_status).to eq(:forbidden)
        expect(execute.message).to eq('You are not authorized to manage flow schedules')
      end
    end

    context 'with a group-level trigger' do
      let(:group_trigger) { create(:ai_flow_trigger, :for_inheritance_consumer) }

      let(:service) { described_class.new(flow_trigger: group_trigger, current_user: current_user) }

      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?)
          .with(current_user, :create_ai_flow_schedule, nil).and_return(true)
        group_trigger.group.namespace_settings.update!(duo_scheduled_triggers_enabled: false)
      end

      it 'reads the group setting instead of raising on the nil project' do
        expect { execute }.not_to raise_error

        expect(execute).to be_error
        expect(execute.http_status).to eq(:forbidden)
        expect(execute.message).to eq('Scheduled automations are turned off')
      end
    end

    context 'with a trigger that has no container' do
      let(:orphan_trigger) { build(:ai_flow_trigger, project: nil) }

      let(:service) { described_class.new(flow_trigger: orphan_trigger, current_user: current_user) }

      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?)
          .with(current_user, :create_ai_flow_schedule, nil).and_return(true)
      end

      # No container means no namespace to read the beta setting from, so the
      # beta gate refuses before the setting check is reached.
      it 'returns a forbidden error without raising' do
        expect(orphan_trigger.container).to be_nil

        expect { execute }.not_to raise_error

        expect(execute).to be_error
        expect(execute.http_status).to eq(:forbidden)
        expect(execute.message).to eq('Scheduled automations require experiment and beta features')
      end
    end

    context 'when experiment and beta features are turned off' do
      before do
        stub_application_setting(instance_level_ai_beta_features_enabled: false)
      end

      it 'returns a forbidden error and creates nothing' do
        expect { execute }.not_to change { Ai::FlowSchedule.count }

        expect(execute).to be_error
        expect(execute.http_status).to eq(:forbidden)
        expect(execute.message).to eq('Scheduled automations require experiment and beta features')
      end

      context 'when the user cannot manage flow schedules' do
        let(:current_user) { create(:user, developer_of: project) }

        it 'fails authorization before disclosing the gate' do
          expect(execute.message).to eq('You are not authorized to manage flow schedules')
        end
      end
    end

    context 'when scheduled triggers are turned off for the project' do
      before do
        project.project_setting.update!(duo_scheduled_triggers_enabled: false)
      end

      it 'returns a forbidden error and creates nothing' do
        expect { execute }.not_to change { Ai::FlowSchedule.count }

        expect(execute).to be_error
        expect(execute.http_status).to eq(:forbidden)
        expect(execute.message).to eq('Scheduled automations are turned off')
      end

      context 'when the user cannot manage flow schedules' do
        let(:current_user) { create(:user, developer_of: project) }

        it 'fails authorization before disclosing the setting' do
          expect(execute.message).to eq('You are not authorized to manage flow schedules')
        end
      end
    end

    context 'when the trigger is group-resident and has no project' do
      let_it_be(:flow_trigger) { create(:ai_flow_trigger, :for_inheritance_consumer) }

      it 'returns an authorization error instead of raising' do
        expect { execute }.not_to change { Ai::FlowSchedule.count }

        expect(execute).to be_error
        expect(execute.http_status).to eq(:forbidden)
        expect(execute.message).to eq('You are not authorized to manage flow schedules')
      end
    end

    context 'when params are invalid' do
      let(:params) { super().merge(cron: 'not a cron') }

      it 'returns the validation error and creates nothing' do
        expect { execute }.not_to change { Ai::FlowSchedule.count }

        expect(execute).to be_error
        expect(execute.message).to include('Cron syntax is invalid')
      end
    end

    context 'when the plan limit is reached' do
      before do
        create(:plan_limits, :default_plan, ai_flow_schedules: 1)
        create(:ai_flow_schedule, flow_trigger: flow_trigger)
      end

      it 'returns the limit error and creates nothing' do
        expect { execute }.not_to change { Ai::FlowSchedule.count }

        expect(execute).to be_error
        expect(execute.message).to include('Maximum number of ai flow schedules (1) exceeded')
      end
    end
  end
end
