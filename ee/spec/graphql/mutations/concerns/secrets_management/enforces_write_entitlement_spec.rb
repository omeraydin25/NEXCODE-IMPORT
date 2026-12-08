# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SecretsManagement::EnforcesWriteEntitlement, feature_category: :secrets_management do
  let_it_be(:current_user) { build_stubbed(:user) }

  let(:namespace) { nil }
  let(:write_ability) { :create_secret }

  # Stands in for `Mutations::BaseMutation`: defines the `field` DSL method
  # the concern's `included do` block calls, and the `ready?` the concern's
  # `ready?` calls `super` into (mirroring `BaseMutation#ready?` returning
  # `true` when not read-only).
  let(:base_mutation_class) do
    Class.new do
      def self.field(*); end

      def ready?(**)
        true
      end
    end
  end

  let(:host_class) do
    ability = write_ability

    Class.new(base_mutation_class) do
      include SecretsManagement::EnforcesWriteEntitlement

      enforces_write_entitlement_for :project_secret, find_by: :project_path

      define_singleton_method(:required_permissions) { [ability] }

      attr_reader :current_user, :namespace

      def initialize(current_user, namespace:)
        @current_user = current_user
        @namespace = namespace
      end

      def find_object(project_path:)
        project_path && namespace
      end
    end
  end

  let(:instance) { host_class.new(current_user, namespace: namespace) }

  describe '.enforces_write_entitlement_for' do
    it 'sets entitlement_payload_key and entitlement_find_by_key on the including class' do
      expect(host_class.entitlement_payload_key).to eq(:project_secret)
      expect(host_class.entitlement_find_by_key).to eq(:project_path)
      expect(host_class.entitlement_write_abilities).to be_nil
    end

    it 'is independent per including class' do
      other_class = Class.new(base_mutation_class) do
        include SecretsManagement::EnforcesWriteEntitlement
        enforces_write_entitlement_for :group_secret, find_by: :group_path, abilities: :create_secret
      end

      expect(other_class.entitlement_payload_key).to eq(:group_secret)
      expect(other_class.entitlement_find_by_key).to eq(:group_path)
      expect(other_class.entitlement_write_abilities).to eq([:create_secret])
      expect(host_class.entitlement_payload_key).to eq(:project_secret)
      expect(host_class.entitlement_find_by_key).to eq(:project_path)
      expect(host_class.entitlement_write_abilities).to be_nil
    end
  end

  describe '#ready?' do
    subject(:result) { instance.ready?(project_path: 'group/project', name: 'SOME_SECRET') }

    context 'when namespace is nil' do
      let(:namespace) { nil }

      it 'does not consume Entitlement.for and falls through to the base ready?' do
        expect(SecretsManagement::Entitlement).not_to receive(:for)

        expect(result).to be(true)
      end
    end

    context 'with a top-level group namespace, and the policy allows the write' do
      let(:namespace) { create(:group) }

      it 'skips its own entitlement lookup and falls through to the base ready?' do
        allow(Ability).to receive(:allowed?).with(current_user, :create_secret, namespace).and_return(true)
        expect(SecretsManagement::Entitlement).not_to receive(:for)

        expect(result).to be(true)
      end
    end

    context 'with a top-level group namespace, and the policy denies the write' do
      let(:namespace) { create(:group) }

      before do
        allow(Ability).to receive(:allowed?).with(current_user, :create_secret, namespace).and_return(false)
      end

      context 'and the entitlement permits writes' do
        it 'falls through to the base ready?' do
          allow(Ability).to receive(:allowed?)
            .with(current_user, :read_group_secrets_manager_status, namespace).and_return(true)
          entitlement = instance_double(SecretsManagement::Entitlement, write_action_denial_reason: nil)
          expect(SecretsManagement::Entitlement).to receive(:for)
            .with(namespace, user: current_user).and_return(entitlement)

          expect(result).to be(true)
        end
      end

      context 'and the entitlement denies writes' do
        before do
          entitlement = instance_double(
            SecretsManagement::Entitlement,
            write_action_denial_reason: :trial_required,
            state: :trial_eligible
          )
          allow(SecretsManagement::Entitlement).to receive(:for).and_return(entitlement)
        end

        context 'and the current user can read the group secrets manager status' do
          before do
            allow(Ability).to receive(:allowed?)
              .with(current_user, :read_group_secrets_manager_status, namespace).and_return(true)
          end

          context 'and the role allows the write' do
            before do
              allow(instance).to receive(:write_allowed_with_unrestricted_entitlement?)
                .with(namespace).and_return(true)
            end

            it 'short-circuits with [false, structured payload] instead of calling the base ready?' do
              expect(result).to eq([
                false,
                {
                  project_secret: nil,
                  errors: [described_class::WRITE_DENIAL_MESSAGE],
                  reason: :trial_required
                }
              ])
            end

            it 'emits denial telemetry for the graphql_mutation surface' do
              expect { result }.to trigger_internal_events('secrets_manager_access_denied').with(
                namespace: namespace,
                user: current_user,
                category: 'SecretsManagement::Entitlement::DenialTelemetry',
                additional_properties: {
                  label: 'trial_required',
                  property: 'graphql_mutation',
                  state: 'trial_eligible',
                  mode: 'enforce'
                }
              )
            end
          end

          context 'and the role does not allow the write' do
            before do
              allow(instance).to receive(:write_allowed_with_unrestricted_entitlement?)
                .with(namespace).and_return(false)
            end

            it 'does not disclose the reason and falls through to the base ready?' do
              expect(result).to be(true)
            end

            it 'does not emit denial telemetry' do
              expect { result }.not_to trigger_internal_events('secrets_manager_access_denied')
            end
          end
        end

        context 'and the current user cannot read the group secrets manager status' do
          before do
            allow(Ability).to receive(:allowed?)
              .with(current_user, :read_group_secrets_manager_status, namespace).and_return(false)
          end

          it 'does not disclose the reason and falls through to the base ready?' do
            expect(result).to be(true)
          end

          it 'does not emit denial telemetry' do
            expect { result }.not_to trigger_internal_events('secrets_manager_access_denied')
          end

          it 'does not look up the entitlement' do
            result

            expect(SecretsManagement::Entitlement).not_to have_received(:for)
          end
        end
      end
    end

    context 'with a top-level group namespace and the write is denied, for real group members' do
      let_it_be(:group) { create(:group) }
      let_it_be(:reporter) { create(:user, reporter_of: group) }
      let_it_be(:owner) { create(:user, owner_of: group) }
      let_it_be(:guest) { create(:user, guest_of: group) }

      let(:namespace) { group }

      before do
        stub_licensed_features(native_secrets_management: true)
        enroll_instance_in_secrets_manager
        stub_secrets_manager_entitlement(state: :blocked, blocked_reason: :credits_exhausted)
      end

      context 'when the mutation needs a Reporter write' do
        context 'when the current user is a Reporter' do
          let(:current_user) { reporter }

          it 'discloses the reason' do
            expect(result).to match([false, a_hash_including(reason: :credits_exhausted)])
          end
        end

        context 'when the current user is a Guest' do
          let(:current_user) { guest }

          it 'does not disclose the reason and falls through to the base ready?' do
            expect(result).to be(true)
          end
        end
      end

      context 'when the mutation needs an Owner write' do
        let(:write_ability) { :provision_secrets_manager }

        context 'when the current user is an Owner' do
          let(:current_user) { owner }

          it 'discloses the reason' do
            expect(result).to match([false, a_hash_including(reason: :credits_exhausted)])
          end
        end

        context 'when the current user is a Reporter' do
          let(:current_user) { reporter }

          it 'does not disclose the reason and falls through to the base ready?' do
            expect(result).to be(true)
          end

          it 'does not emit denial telemetry' do
            expect { result }.not_to trigger_internal_events('secrets_manager_access_denied')
          end
        end
      end
    end

    context 'with a project namespace under a top-level group' do
      let(:root_group) { create(:group) }
      let(:namespace) { create(:project, group: root_group) }
      let(:write_ability) { :create_project_secrets }

      before do
        allow(Ability).to receive(:allowed?)
          .with(current_user, :create_project_secrets, namespace).and_return(false)
        allow(instance).to receive(:write_allowed_with_unrestricted_entitlement?)
          .with(namespace).and_return(true)
      end

      it "resolves entitlement against the project's root_ancestor group" do
        allow(Ability).to receive(:allowed?)
          .with(current_user, :read_project_secrets_manager_status, namespace).and_return(true)
        entitlement = instance_double(SecretsManagement::Entitlement, write_action_denial_reason: nil)
        expect(SecretsManagement::Entitlement).to receive(:for)
          .with(root_group, user: current_user).and_return(entitlement)

        expect(result).to be(true)
      end

      context 'and the write is denied' do
        it 'checks the read_project_secrets_manager_status ability against the project itself, ' \
          'not the root group' do
          entitlement = instance_double(
            SecretsManagement::Entitlement, write_action_denial_reason: :ineligible, state: :ineligible
          )
          allow(SecretsManagement::Entitlement).to receive(:for).and_return(entitlement)
          expect(Ability).to receive(:allowed?)
            .with(current_user, :read_project_secrets_manager_status, namespace).and_return(true)

          expect(result).to eq([
            false,
            {
              project_secret: nil,
              errors: [described_class::WRITE_DENIAL_MESSAGE],
              reason: :ineligible
            }
          ])
        end
      end
    end

    context 'with a project in a personal namespace (root_ancestor is not a Group)' do
      let_it_be(:namespace) { create(:project, :in_user_namespace) }

      let(:write_ability) { :create_project_secrets }

      it 'passes nil as the entitlement namespace (instance-level entitlement)' do
        entitlement = instance_double(
          SecretsManagement::Entitlement, write_action_denial_reason: :ineligible, state: :ineligible
        )
        expect(SecretsManagement::Entitlement).to receive(:for)
          .with(nil, user: current_user).and_return(entitlement)
        allow(Ability).to receive(:allowed?)
          .with(current_user, :create_project_secrets, namespace).and_return(false)
        allow(Ability).to receive(:allowed?)
          .with(current_user, :read_project_secrets_manager_status, namespace).and_return(true)
        allow(instance).to receive(:write_allowed_with_unrestricted_entitlement?)
          .with(namespace).and_return(true)

        expect(result).to eq([
          false,
          {
            project_secret: nil,
            errors: [described_class::WRITE_DENIAL_MESSAGE],
            reason: :ineligible
          }
        ])
      end
    end
  end
end
