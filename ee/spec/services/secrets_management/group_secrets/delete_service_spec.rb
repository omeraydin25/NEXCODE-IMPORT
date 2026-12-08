# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SecretsManagement::GroupSecrets::DeleteService, :gitlab_secrets_manager, feature_category: :secrets_management do
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be(:user) { create(:user) }

  let(:secrets_manager) { create(:group_secrets_manager, group: group) }
  let(:full_namespace_path) { secrets_manager.full_group_namespace_path }
  let(:service) { described_class.new(group, user) }
  let(:name) { 'TEST_SECRET' }
  let(:description) { 'test description' }
  let(:value) { 'the-secret-value' }
  let(:environment) { 'prod' }
  let(:protected) { true }

  let(:execute_params) { name }

  subject(:result) { service.execute(execute_params) }

  before_all do
    group.add_owner(user)
  end

  def provision_secrets_manager(secrets_manager, user)
    provision_group_secrets_manager(secrets_manager, user)
  end

  def create_initial_secret
    SecretsManagement::GroupSecrets::CreateService.new(group, user).execute(
      name: name,
      description: description,
      value: value,
      environment: environment,
      protected: protected
    )
  end

  it_behaves_like 'a service for deleting a secret', 'group'

  describe '#execute', :aggregate_failures do
    before do
      provision_secrets_manager(secrets_manager, user)
      create_initial_secret
    end

    context 'when the secret exists' do
      it 'deletes a group secret and cleans up everything' do
        expect(result).to be_success
        expect(result.payload[:secret]).to be_present
        expect(result.payload[:secret].name).to eq(name)
        expect(result.payload[:secret].description).to eq(description)
        expect(result.payload[:secret].environment).to eq(environment)
        expect(result.payload[:secret].protected).to be true

        expect_kv_secret_not_to_exist(
          group.secrets_manager.full_group_namespace_path,
          group.secrets_manager.ci_secrets_mount_path,
          secrets_manager.ci_data_path(name)
        )

        # Since this was the only secret, the policy should be completely deleted
        policy_name = group.secrets_manager.ci_policy_name_for_environment(environment, protected: protected)
        expect_policy_not_to_exist(
          group.secrets_manager.full_group_namespace_path,
          policy_name
        )
      end

      context 'with rotation information rows' do
        let_it_be(:other_group) { create(:group) }

        let!(:version_one) { create(:group_secret_rotation_info, group: group, secret_name: name) }
        let!(:version_three) do
          create(:group_secret_rotation_info, group: group, secret_name: name, secret_metadata_version: 3)
        end

        let!(:other_secret_row) { create(:group_secret_rotation_info, group: group, secret_name: 'OTHER') }
        let!(:other_group_row) { create(:group_secret_rotation_info, group: other_group, secret_name: name) }

        it 'deletes every rotation row for the secret and no others' do
          expect(result).to be_success

          expect(SecretsManagement::GroupSecretRotationInfo.where(id: [version_one.id, version_three.id])).to be_empty
          expect(other_secret_row.reload).to be_persisted
          expect(other_group_row.reload).to be_persisted
        end

        context 'when the OpenBao delete fails' do
          before do
            allow(service).to receive(:user_client).and_wrap_original do |orig|
              client = orig.call
              allow(client).to receive(:delete_kv_secret)
                .and_raise(SecretsManagement::SecretsManagerClient::ApiError, 'permission denied')
              client
            end
          end

          it 'keeps the rotation rows' do
            expect { result }.to raise_error(SecretsManagement::SecretsManagerClient::ApiError)

            expect(version_one.reload).to be_persisted
            expect(version_three.reload).to be_persisted
          end
        end

        context 'when the policy refresh fails' do
          before do
            allow(service).to receive(:refresh_secret_ci_policies)
              .and_raise(SecretsManagement::SecretsManagerClient::ApiError, 'policy write failed')
          end

          it 'keeps the rotation rows' do
            expect { result }.to raise_error(SecretsManagement::SecretsManagerClient::ApiError)

            expect(version_one.reload).to be_persisted
            expect(version_three.reload).to be_persisted
          end
        end
      end
    end

    context 'when the secret has a value but no custom metadata' do
      let(:execute_params) { 'MALFORMED_SECRET' }

      before do
        secrets_manager_client
          .with_namespace(full_namespace_path)
          .update_kv_secret(secrets_manager.ci_secrets_mount_path, secrets_manager.ci_data_path(execute_params), 'x')
      end

      it 'deletes the secret and leaves other policies alone' do
        expect(result).to be_success
        expect(result.payload[:secret].environment).to be_nil

        expect_kv_secret_not_to_exist(
          full_namespace_path,
          secrets_manager.ci_secrets_mount_path,
          secrets_manager.ci_data_path(execute_params)
        )
        expect_policy_to_exist(
          full_namespace_path,
          secrets_manager.ci_policy_name_for_environment(environment, protected: protected)
        )
      end
    end

    context 'when the user can delete secrets but not read their metadata' do
      let_it_be(:reporter) { create(:user, reporter_of: group) }

      let(:service) { described_class.new(group, reporter) }
      let(:actions) { %w[delete read_value] }

      before do
        update_group_secrets_permission(
          user: user, group: group, actions: actions, principal: { id: reporter.id, type: 'User' }
        )
      end

      it 'deletes the secret' do
        expect(result).to be_success
        expect_kv_secret_not_to_exist(
          full_namespace_path, secrets_manager.ci_secrets_mount_path, secrets_manager.ci_data_path(name)
        )
      end

      context 'when the grant has no delete' do
        let(:actions) { %w[read_value] }

        it 'raises the permission error' do
          expect { result }.to raise_error(SecretsManagement::SecretsManagerClient::ApiError, /permission denied/)
        end
      end
    end

    context 'when multiple secrets share the same policy' do
      let(:second_secret_name) { 'SECOND_SECRET' }
      let(:second_secret_environment) { environment }

      let(:second_secret_protected) { protected }

      before do
        # Create a second secret with the same environment and protected flag
        # This will share the same policy as the first secret
        SecretsManagement::GroupSecrets::CreateService.new(group, user).execute(
          name: second_secret_name,
          value: 'second-value',
          environment: second_secret_environment,
          protected: second_secret_protected,
          description: 'Second secret'
        )
      end

      it 'deletes the secret but preserves the policy with remaining secret paths' do
        expect(result).to be_success

        expect_kv_secret_not_to_exist(
          group.secrets_manager.full_group_namespace_path,
          group.secrets_manager.ci_secrets_mount_path,
          secrets_manager.ci_data_path(name)
        )

        policy_name = group.secrets_manager.ci_policy_name_for_environment(environment, protected: protected)

        client = secrets_manager_client.with_namespace(secrets_manager.full_group_namespace_path)
        updated_policy = client.get_policy(policy_name)
        expect(updated_policy).to be_present

        # First secret paths should be removed from the policy
        first_path = group.secrets_manager.ci_full_path(name)
        expect(updated_policy.paths.keys).not_to include(first_path)

        # Second secret should still have its paths and capabilities
        second_path = group.secrets_manager.ci_full_path(second_secret_name)
        expect(updated_policy.paths[second_path].capabilities).to include('read')
      end
    end

    context 'when deleting with different environment and protected combinations' do
      context 'when environment is wildcard' do
        let(:environment) { '*' }

        it 'deletes the secret and cleans up the policy' do
          expect(result).to be_success

          expect_kv_secret_not_to_exist(
            group.secrets_manager.full_group_namespace_path,
            group.secrets_manager.ci_secrets_mount_path,
            secrets_manager.ci_data_path(name)
          )

          policy_name = group.secrets_manager.ci_policy_name_for_environment('*', protected: protected)
          expect_policy_not_to_exist(
            group.secrets_manager.full_group_namespace_path,
            policy_name
          )
        end
      end

      context 'when protected is false' do
        let(:protected) { false }

        it 'deletes the secret and cleans up the correct policy' do
          expect(result).to be_success

          expect_kv_secret_not_to_exist(
            group.secrets_manager.full_group_namespace_path,
            group.secrets_manager.ci_secrets_mount_path,
            secrets_manager.ci_data_path(name)
          )

          policy_name = group.secrets_manager.ci_policy_name_for_environment(environment, protected: false)
          expect_policy_not_to_exist(
            group.secrets_manager.full_group_namespace_path,
            policy_name
          )
        end
      end
    end
  end
end
