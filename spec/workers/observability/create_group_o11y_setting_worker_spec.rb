# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Observability::CreateGroupO11ySettingWorker, feature_category: :observability do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }

  let(:worker) { described_class.new }
  let(:provisioner_url) { 'https://provisioner.example.com/api/v1/provision_requests' }
  let(:metadata) { {} }

  before do
    stub_application_setting(o11y_provisioner_url: provisioner_url, o11y_provisioner_api_key: SecureRandom.hex(16))
    stub_request(:post, provisioner_url).to_return(status: 201)
    allow(worker).to receive(:log_extra_metadata_on_done) { |key, value| metadata[key] = value }
  end

  describe '.sidekiq_retries_exhausted' do
    it 'reports the final failure' do
      exception = described_class::TransientProvisioningError.new('Observability provisioning failed')

      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
        an_instance_of(described_class::ProvisioningError).and(having_attributes(message: exception.message)),
        namespace_id: group.id, user_id: user.id, status: 'retries_exhausted'
      )

      described_class.sidekiq_retries_exhausted_block.call({ 'args' => [user.id, group.id, nil] }, exception)
    end
  end

  describe '#perform' do
    subject(:perform) { worker.perform(user.id, group.id) }

    def setting
      group.reload.observability_group_o11y_setting
    end

    def perform_and_rescue_retry_error
      perform
      nil
    rescue described_class::TransientProvisioningError => e
      e
    end

    context 'when the user or namespace is missing' do
      where(:user_id, :namespace_id) do
        ref(:non_existing_record_id) | ref(:existing_group_id)
        ref(:existing_user_id)       | ref(:non_existing_record_id)
      end

      with_them do
        let(:existing_group_id) { group.id }
        let(:existing_user_id) { user.id }

        subject(:perform) { worker.perform(user_id, namespace_id) }

        it 'logs the status without calling the provisioner' do
          perform

          expect(metadata).to include(status: 'missing_entities', namespace_id: namespace_id)
          expect(WebMock).not_to have_requested(:post, provisioner_url)
          expect(setting).to be_nil
        end
      end
    end

    context 'when the provisioner accepts the request' do
      it 'creates the setting from the values sent to the provisioner' do
        perform

        expect(WebMock).to have_requested(:post, provisioner_url).with(
          body: hash_including(
            'o11y_provision_request' => hash_including(
              'group_id' => group.id,
              'email' => user.email,
              'password' => setting.o11y_service_password,
              'encryption_key' => setting.o11y_service_post_message_encryption_key,
              'user_name' => user.name,
              'group_path' => group.full_path
            )
          )
        )
        expect(setting).to have_attributes(
          o11y_service_name: group.id.to_s,
          o11y_service_user_email: "#{group.id}@gitlab-o11y.com",
          o11y_service_password: match(/\A[a-f0-9]{32}\z/),
          o11y_service_post_message_encryption_key: match(/\A[a-f0-9]{64}\z/)
        )
        expect(metadata).to include(status: 'success', namespace_id: group.id)
      end

      it 'creates the export CI variable and schedules a backfill' do
        expect(Ci::Observability::GroupExportWorker).to receive(:perform_in).with(1.hour, group.id)

        expect { perform }.to change { group.variables.count }.by(1)
        expect(group.variables.find_by(key: 'GITLAB_OBSERVABILITY_EXPORT')).to have_attributes(
          value: 'traces,metrics,logs', variable_type: 'env_var', protected: false, masked: false, raw: false
        )
      end

      context 'when CI variable creation fails' do
        before do
          allow_next_instance_of(Ci::ChangeVariablesService) do |instance|
            allow(instance).to receive(:execute).and_return(false)
          end
        end

        it 'keeps the setting, logs the error and skips the backfill' do
          allow(Gitlab::AppLogger).to receive(:error).and_call_original
          expect(Ci::Observability::GroupExportWorker).not_to receive(:perform_in)

          expect { perform }.not_to change { group.variables.count }
          expect(setting).to be_present
          expect(Gitlab::AppLogger).to have_received(:error).with(hash_including(
            message: 'Failed to create CI variable for observability export', namespace_id: group.id, user_id: user.id
          ))
        end
      end
    end

    context 'when a temporary setting with credentials exists' do
      let!(:temporary_setting) do
        create(:observability_group_o11y_setting, group: group,
          o11y_service_password: SecureRandom.hex(16),
          o11y_service_post_message_encryption_key: SecureRandom.hex(32))
      end

      it 'sends and keeps the stored credentials' do
        password = temporary_setting.o11y_service_password
        encryption_key = temporary_setting.o11y_service_post_message_encryption_key

        perform

        expect(WebMock).to have_requested(:post, provisioner_url).with(
          body: hash_including(
            'o11y_provision_request' => hash_including('password' => password, 'encryption_key' => encryption_key)
          )
        )
        expect(temporary_setting.reload).to have_attributes(
          o11y_service_password: password, o11y_service_post_message_encryption_key: encryption_key
        )
        expect(metadata).to include(status: 'success')
      end
    end

    context 'when provisioning fails' do
      def stub_provisioner_response(response)
        case response
        when :not_configured then stub_application_setting(o11y_provisioner_url: '', o11y_provisioner_api_key: nil)
        when Class then stub_request(:post, provisioner_url).to_raise(response)
        else stub_request(:post, provisioner_url).to_return(status: response)
        end
      end

      context 'when the failure is permanent' do
        where(:response, :status, :http_status) do
          :not_configured | 'not_configured' | nil
          401             | 'http_error'     | 401
          409             | 'http_error'     | 409
          422             | 'http_error'     | 422
        end

        with_them do
          before do
            stub_provisioner_response(response)
          end

          it 'logs and reports the failure and creates no setting' do
            expect(Ci::Observability::GroupExportWorker).not_to receive(:perform_in)
            expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
              an_instance_of(described_class::ProvisioningError),
              namespace_id: group.id, user_id: user.id, status: status, http_status: http_status
            )

            perform

            expect(metadata).to include(status: status, namespace_id: group.id)
            expect(metadata[:http_status]).to eq(http_status)
            expect(setting).to be_nil
          end
        end
      end

      context 'when the failure is transient' do
        where(:response, :status, :http_status) do
          429      | 'http_error'    | 429
          500      | 'http_error'    | 500
          503      | 'http_error'    | 503
          EOFError | 'request_error' | nil
        end

        with_them do
          before do
            stub_provisioner_response(response)
          end

          it 'logs the status, creates no setting, and raises a retryable error without reporting it' do
            expect(Ci::Observability::GroupExportWorker).not_to receive(:perform_in)
            expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

            expect { perform }.to raise_error(described_class::TransientProvisioningError, /#{status}/)

            expect(metadata).to include(status: status, namespace_id: group.id)
            expect(metadata[:http_status]).to eq(http_status)
            expect(setting).to be_nil
          end
        end
      end
    end

    context 'when saving the setting fails after the provisioner accepts the request' do
      before do
        allow_next_instance_of(::Observability::GroupO11ySettingsUpdateService) do |instance|
          allow(instance).to receive(:execute).and_return(ServiceResponse.error(message: 'Database error'))
        end
      end

      it 'logs and reports the failure and skips the backfill' do
        expect(Ci::Observability::GroupExportWorker).not_to receive(:perform_in)
        expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
          an_instance_of(described_class::ProvisioningError),
          namespace_id: group.id, user_id: user.id, status: 'database_failed'
        )

        perform

        expect(metadata).to include(status: 'database_failed', error: 'Database error')
        expect(setting).to be_nil
      end
    end

    context 'when logging' do
      let!(:temporary_setting) do
        create(:observability_group_o11y_setting, group: group,
          o11y_service_password: SecureRandom.hex(16),
          o11y_service_post_message_encryption_key: SecureRandom.hex(32))
      end

      let(:logged) { [] }

      where(:response_status) { [201, 422, 500] }

      with_them do
        before do
          stub_request(:post, provisioner_url).to_return(status: response_status)

          levels = %i[debug info warn error]
          [Gitlab::AppLogger, Sidekiq.logger].product(levels).each do |logger, level|
            allow(logger).to receive(level) { |message| logged << message }
          end
        end

        it 'never logs the credentials' do
          secrets = temporary_setting.values_at(:o11y_service_password, :o11y_service_post_message_encryption_key)

          perform_and_rescue_retry_error

          output = (logged + metadata.values).map(&:to_s).join("\n")
          secrets.each { |secret| expect(output).not_to include(secret) }
        end
      end
    end

    context 'with a personal namespace' do
      let_it_be(:namespace_owner) { create(:user, :with_namespace) }
      let_it_be(:user_namespace) { namespace_owner.namespace }
      let_it_be(:personal_project) { create(:project, :empty_repo, namespace: user_namespace) }
      let_it_be(:other_project) { create(:project) }

      let(:project_id) { personal_project.id }

      subject(:perform) { worker.perform(namespace_owner.id, user_namespace.id, project_id) }

      it 'creates the setting and puts the CI variable on the project without a backfill' do
        expect(Ci::Observability::GroupExportWorker).not_to receive(:perform_in)

        expect { perform }.to change { personal_project.variables.count }.by(1)
        expect(user_namespace.reload.observability_group_o11y_setting.o11y_service_name)
          .to eq(user_namespace.id.to_s)
        expect(personal_project.variables.find_by(key: 'GITLAB_OBSERVABILITY_EXPORT').value)
          .to eq('traces,metrics,logs')
      end

      where(:case_name, :project_id) do
        'project outside the namespace' | ref(:other_project_id)
        'no project'                    | nil
      end

      with_them do
        let(:other_project_id) { other_project.id }

        it 'creates the setting, logs the missing container and creates no CI variable' do
          allow(Gitlab::AppLogger).to receive(:error).and_call_original

          expect { perform }.not_to change { Ci::Variable.count }
          expect(user_namespace.reload.observability_group_o11y_setting).to be_present
          expect(Gitlab::AppLogger).to have_received(:error)
            .with(hash_including(message: 'No CI variable container available for observability export'))
        end
      end
    end
  end
end
