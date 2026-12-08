# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Observability::AccessRequestService, feature_category: :observability do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:group) { create(:group) }
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:experimental_group) { create(:group) }
  let_it_be(:deployer_project) { create(:project, group: experimental_group, path: 'o11y_aws_deployer') }

  subject(:service) { described_class.new(group, user) }

  describe '#execute' do
    shared_examples 'returns error with status' do |message, status|
      it "returns #{status} error: #{message}" do
        result = service.execute
        expect(result).to be_error
        expect(result.message).to eq(message)
        expect(result.http_status).to eq(status)
      end
    end

    context 'with invalid parameters' do
      it_behaves_like 'returns error with status', 'Namespace is required', :bad_request do
        subject(:service) { described_class.new(nil, user) }
      end

      it_behaves_like 'returns error with status', 'User is required', :bad_request do
        subject(:service) { described_class.new(group, nil) }
      end
    end

    context 'when user has developer access' do
      before_all do
        group.add_developer(user)
      end

      context 'with valid parameters' do
        it 'creates a confidential issue with correct content and author', :freeze_time do
          result = service.execute

          expect(result).to be_success

          issue = result[:issue]
          expect(issue).to be_confidential
          expect(issue.title).to eq("Request Observability Access for #{group.name}")
          expect(issue.author).to eq(Users::Internal.admin_bot)
          expect(issue.project.namespace).to eq(group)

          description = issue.description
          expect(description).to include(user.name)
          expect(description).to include("@#{user.username}")
          expect(description).to include(user.email)
          expect(description).to include(group.name)
          expect(description).to include("Namespace ID:** #{group.id}")
          expect(description).to include("Member Count:** #{group.members.count}")
          expect(description).to include("Request Date:** #{Time.current.strftime('%Y-%m-%d %H:%M:%S UTC')}")
        end

        it 'returns existing issue when one already exists and does not create a new one' do
          existing_issue = create(:issue,
            project: project,
            title: "Request Observability Access for #{group.name}",
            author: Users::Internal.admin_bot,
            confidential: true,
            state: 'opened'
          )

          expect(Issues::CreateService).not_to receive(:new)
          expect(Observability::CreateGroupO11ySettingWorker).not_to receive(:perform_async)
          result = service.execute

          expect(result).to be_success
          expect(result[:issue]).to eq(existing_issue)
          expect(Issue.count).to eq(1)
        end

        it 'enqueues CreateGroupO11ySettingWorker job when issue creation succeeds' do
          expect(Observability::CreateGroupO11ySettingWorker).to receive(:perform_async)
            .with(user.id, group.id, nil)

          result = service.execute
          expect(result).to be_success
        end

        it 'creates a temporary observability setting for the group when issue creation succeeds' do
          allow(Observability::CreateGroupO11ySettingWorker).to receive(:perform_async)

          expect { service.execute }.to change { group.reload.observability_group_o11y_setting }.from(nil)

          setting = group.observability_group_o11y_setting
          expect(setting.o11y_service_url).to eq("https://#{group.id}.gitlab-o11y.com")
          expect(setting.o11y_service_name).to eq(group.id.to_s)
          expect(setting.o11y_service_user_email).to eq("#{group.id}@gitlab-o11y.com")
          expect(setting.o11y_service_password).to match(/\A[a-f0-9]{32}\z/)
          expect(setting.o11y_service_post_message_encryption_key).to match(/\A[a-f0-9]{64}\z/)
        end

        it 'does not create a temporary observability setting when one already exists' do
          allow(Observability::CreateGroupO11ySettingWorker).to receive(:perform_async)
          existing_setting = create(:observability_group_o11y_setting, group: group)

          expect(::Observability::GroupO11ySettingsUpdateService).not_to receive(:new)
          expect { service.execute }.not_to change { ::Observability::GroupO11ySetting.count }
          expect(group.reload.observability_group_o11y_setting).to eq(existing_setting)
        end

        context 'when the temporary observability setting cannot be saved' do
          before do
            group.reload # drops a setting cached on the shared group by an earlier example

            allow_next_instance_of(::Observability::GroupO11ySettingsUpdateService) do |instance|
              allow(instance).to receive(:execute).and_return(ServiceResponse.error(message: 'Database error'))
            end
          end

          it 'reports the failure and still enqueues the worker' do
            expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
              an_instance_of(described_class::TemporarySettingError).and(having_attributes(message: 'Database error')),
              namespace_id: group.id,
              user_id: user.id
            )
            expect(Observability::CreateGroupO11ySettingWorker).to receive(:perform_async)
              .with(user.id, group.id, nil)

            expect(service.execute).to be_success
          end
        end
      end

      context 'with system dependencies unavailable' do
        it_behaves_like 'returns error with status', 'Project not found', :not_found do
          before do
            allow(Rails.env).to receive(:production?).and_return(false)
            allow(group).to receive_message_chain(:projects, :projects_order_id_asc, :first).and_return(nil)
          end
        end
      end

      context 'when issue creation fails' do
        where(:errors, :message) do
          'Issue creation failed'                    | 'Issue creation failed'
          ['Title required', 'Description too long'] | 'Title required, Description too long'
        end

        with_them do
          before do
            allow_next_instance_of(Issues::CreateService) do |instance|
              allow(instance).to receive(:execute).and_return(ServiceResponse.error(message: errors))
            end
          end

          it 'returns the errors without enqueueing the worker' do
            expect(Observability::CreateGroupO11ySettingWorker).not_to receive(:perform_async)

            result = service.execute

            expect(result).to be_error
            expect(result.message).to eq(message)
            expect(result.http_status).to eq(:unprocessable_entity)
          end
        end
      end
    end

    context 'when an ancestor group already has an observability setting' do
      let_it_be(:parent_group) { create(:group, name: 'Covering Parent') }
      let_it_be(:subgroup) { create(:group, parent: parent_group) }
      let_it_be(:subgroup_project) { create(:project, group: subgroup) }
      let_it_be(:parent_setting) { create(:observability_group_o11y_setting, group: parent_group) }

      let(:message) do
        format(s_('Observability|Observability is already enabled through the %{group_name} group.'),
          group_name: parent_group.full_name)
      end

      subject(:service) { described_class.new(subgroup, user) }

      before_all do
        parent_group.add_developer(user)
      end

      it 'refuses the request without creating an issue, setting or worker job', :aggregate_failures do
        expect(Observability::CreateGroupO11ySettingWorker).not_to receive(:perform_async)

        result = nil
        expect { result = service.execute }
          .to not_change { Issue.count }
          .and not_change { ::Observability::GroupO11ySetting.count }

        expect(result).to be_error
        expect(result.message).to eq(message)
        expect(result.http_status).to eq(:conflict)
      end

      it 'refuses the request even when an open access request issue already exists', :aggregate_failures do
        create(:issue,
          project: subgroup_project,
          title: "Request Observability Access for #{subgroup.name}",
          author: Users::Internal.admin_bot,
          confidential: true,
          state: 'opened'
        )

        result = service.execute

        expect(result).to be_error
        expect(result.message).to eq(message)
        expect(result.http_status).to eq(:conflict)
      end
    end

    context 'when the user is not authorized' do
      let_it_be(:guest) { create(:user, guest_of: group) }
      let_it_be(:developer) { create(:user, developer_of: group) }

      where(:case_name, :requester, :flag_enabled) do
        'feature flag is disabled' | ref(:developer) | false
        'user is not a member'     | ref(:user)      | true
        'user is a guest'          | ref(:guest)     | true
      end

      with_them do
        subject(:service) { described_class.new(group, requester) }

        before do
          stub_feature_flags(observability_sass_features: flag_enabled)
        end

        it_behaves_like 'returns error with status', 'You are not authorized to request observability access',
          :forbidden
      end
    end

    context 'with personal namespace' do
      let_it_be(:owner) { create(:user, :with_namespace) }
      let_it_be(:user_namespace) { owner.namespace }
      let_it_be(:personal_project) { create(:project, :empty_repo, namespace: user_namespace) }
      let_it_be(:other_user) { create(:user) }
      let_it_be(:other_project) { create(:project) }

      subject(:service) { described_class.new(user_namespace, owner, project: personal_project) }

      context 'with valid parameters' do
        it 'creates a confidential issue with namespace-based content' do
          result = service.execute

          expect(result).to be_success

          issue = result[:issue]
          expect(issue).to be_confidential
          expect(issue.title).to eq("Request Observability Access for #{user_namespace.name}")

          description = issue.description
          expect(description).to include(owner.name)
          expect(description).to include("Namespace ID:** #{user_namespace.id}")
          expect(description).to include('Namespace Type:** Personal namespace')
          expect(description).to include('Member Count:** 1')
        end

        it 'enqueues worker with namespace id and project id' do
          expect(Observability::CreateGroupO11ySettingWorker).to receive(:perform_async)
            .with(owner.id, user_namespace.id, personal_project.id)

          service.execute
        end
      end

      context 'when access is forbidden' do
        where(:scenario, :service_user, :service_project, :flag_enabled) do
          'feature flag is disabled'             | ref(:owner)      | ref(:personal_project) | false
          'user is not the namespace owner'      | ref(:other_user) | ref(:personal_project) | true
          'project is nil'                       | ref(:owner)      | nil                    | true
          'project does not belong to namespace' | ref(:owner)      | ref(:other_project)    | true
        end

        with_them do
          subject(:service) { described_class.new(user_namespace, service_user, project: service_project) }

          before do
            stub_feature_flags(observability_saas_features_user_namespace: flag_enabled)
          end

          it_behaves_like 'returns error with status', 'You are not authorized to request observability access',
            :forbidden
        end
      end
    end
  end

  describe 'issue content' do
    let_it_be(:special_user) do
      create(:user, name: 'Test "User" & Co.', username: 'test_user_123', developer_of: group)
    end

    subject(:service) { described_class.new(group, special_user) }

    it 'keeps special characters in the description' do
      description = service.execute[:issue].description

      expect(description).to include('Test "User" & Co.')
      expect(description).to include('@test_user_123')
    end
  end

  describe 'project selection' do
    before_all do
      group.add_developer(user)
    end

    where(:production, :expected_project) do
      false | ref(:project)
      true  | ref(:deployer_project)
    end

    with_them do
      before do
        allow(Rails.env).to receive(:production?).and_return(production)
        allow(Project).to receive(:find_by_id).with(described_class::DEPLOYER_PROJECT_ID).and_return(deployer_project)
      end

      it 'creates the issue in the expected project as the admin bot' do
        expect(Issues::CreateService).to receive(:new).with(
          container: expected_project,
          current_user: Users::Internal.admin_bot,
          params: hash_including(title: "Request Observability Access for #{group.name}", confidential: true)
        ).and_call_original

        service.execute
      end
    end
  end
end
