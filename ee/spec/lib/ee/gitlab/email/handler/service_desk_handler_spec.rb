# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Email::Handler::ServiceDeskHandler, feature_category: :service_desk do
  include ServiceDeskHelper
  include WorkItemTypeVisibilityHelpers
  include_context 'email shared context'

  before do
    stub_incoming_email_setting(enabled: true, address: "incoming+%{key}@appmail.adventuretime.ooo")
    stub_config_setting(host: 'localhost')
  end

  let(:email_raw) { email_fixture('emails/service_desk.eml') }
  let_it_be_with_refind(:group) { create(:group, :private, name: "email") }

  let(:expected_description) do
    "Service desk stuff!\n\n```\na = b\n```\n\n`/label ~label1`\n`/assign @user1`\n`/close`"
  end

  context 'when service desk is enabled for the project' do
    let_it_be_with_reload(:project) { create(:project, :small_repo, :private, group: group, path: 'test', service_desk_enabled: true) }

    before do
      allow(::ServiceDesk).to receive(:supported?).and_return(true)
    end

    context 'when everything is fine' do
      context 'when using issue templates' do
        context 'with templates that are inherited' do
          let_it_be_with_reload(:settings) { create(:service_desk_setting, project: project) }
          let_it_be_with_reload(:project_with_instance_template) { create(:project, :custom_repo, files: { '.gitlab/issue_templates/inherited_instance_template.md' => 'instance template' }) }

          context 'when inherited from instance' do
            before do
              stub_licensed_features(custom_file_templates: true)
              stub_ee_application_setting(file_template_project: project_with_instance_template)
            end

            it 'appends instance issue description template' do
              settings.update!(issue_template_key: 'inherited_instance_template')

              receiver.execute

              issue_description = Issue.last.description
              expect(issue_description).to include(expected_description)
              expect(issue_description.lines.last).to eq('instance template')
            end
          end

          context 'when inherited from groups' do
            let_it_be_with_reload(:project_with_group_template) { create(:project, :custom_repo, files: { '.gitlab/issue_templates/inherited_group_template.md' => 'group template' }) }

            before do
              stub_licensed_features(custom_file_templates_for_namespace: true)
            end

            it 'appends group issue description template' do
              create(:project_group_link, project: project_with_group_template, group: group)
              create(:namespace_template_setting, namespace: group, file_template_project_id: project_with_group_template.id)
              settings.update!(issue_template_key: 'inherited_group_template')

              receiver.execute
              issue_description = Issue.last.description
              expect(issue_description).to include(expected_description)
              expect(issue_description.lines.last).to eq('group template')
            end
          end
        end

        context 'with quick actions' do
          context 'when assigning ticket to epic' do
            let_it_be_with_reload(:user) { create(:user) }
            let_it_be_with_reload(:settings) { create(:service_desk_setting, project: project) }

            before do
              stub_licensed_features(epics: true)
            end

            it 'assigns epic' do
              epic = create(:epic, group: group)
              file_content = "/epic #{epic.to_reference}"
              set_template_file('assign_epic_to_ticket', file_content)

              receiver.execute

              expect(WorkItem.last.epic).to eq(epic)
            end
          end

          context 'when applying current iteration' do
            let_it_be_with_reload(:user) { create(:user) }
            let_it_be_with_reload(:settings) { create(:service_desk_setting, project: project) }

            before do
              setup_attachment
              stub_licensed_features(iterations: true)
            end

            it 'applies the current iteration using quick actions in a private group' do
              cadence = create(:iterations_cadence, group: group)
              iteration = create(:iteration, :current, :skip_future_date_validation, iterations_cadence: cadence,
                start_date: 1.day.ago, due_date: 6.days.from_now)
              set_template_file('with_iteration', %(Text from template \n/iteration --current))

              receiver.execute

              expect(WorkItem.last.iteration).to eq(iteration)
            end
          end

          context 'when setting a disabled work item type' do
            let_it_be_with_reload(:user) { create(:user) }
            let_it_be_with_reload(:settings) { create(:service_desk_setting, project: project) }

            before do
              stub_licensed_features(configurable_work_item_types: true)
              disable_work_item_types(project.project_namespace, :incident)
            end

            it 'creates a ticket' do
              set_template_file('with_disabled_type', %(Text from template \n/type Incident))

              expect { receiver.execute }.to change { WorkItem.count }.by(1)
              expect(WorkItem.last.work_item_type.base_type).to eq('ticket')
            end
          end
        end
      end
    end
  end
end
