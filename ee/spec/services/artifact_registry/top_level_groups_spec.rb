# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::TopLevelGroups, feature_category: :artifact_registry do
  let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- linked groups come from the default organization
  let_it_be_with_reload(:organization) { create(:organization) }
  let_it_be_with_reload(:linked_group) { create(:group, organization: default_organization) }

  describe '.first_two' do
    subject(:first_two) { described_class.first_two(organization) }

    context 'when the organization has top-level groups of its own' do
      # A link is only created on an empty organization, so the own group comes after it.
      before_all do
        create(:organization_linked_group, organization: organization, group: linked_group)
      end

      let_it_be(:own_group) { create(:group, organization: organization) }

      it { is_expected.to eq([own_group]) }

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(artifact_registry_linked_group: false)
        end

        it { is_expected.to eq([own_group]) }
      end
    end

    context 'when the organization has no top-level groups and links one' do
      before_all do
        create(:organization_linked_group, organization: organization, group: linked_group)
      end

      it { is_expected.to eq([linked_group]) }

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(artifact_registry_linked_group: false)
        end

        it { is_expected.to be_empty }
      end

      context 'when the feature flag is enabled for this organization only' do
        before do
          stub_feature_flags(artifact_registry_linked_group: organization)
        end

        it { is_expected.to eq([linked_group]) }
      end

      context 'when the feature flag is enabled for another organization only' do
        before do
          stub_feature_flags(artifact_registry_linked_group: create(:organization))
        end

        it { is_expected.to be_empty }
      end

      context 'when the member sync of linked groups is off' do
        before do
          stub_organization_release(org_linked_group: false)
        end

        it { is_expected.to be_empty }
      end

      context 'when the linked group has moved under another group' do
        before do
          new_parent = create(:group, organization: default_organization)
          Group.id_in(linked_group.id).update_all(parent_id: new_parent.id)
        end

        it { is_expected.to be_empty }
      end

      context 'when the linked group has already moved out of the default organization' do
        # Updates the row, not the shared record: a rollback would not restore its in-memory attributes.
        before do
          Group.id_in(linked_group.id).update_all(organization_id: create(:organization).id)
        end

        it { is_expected.to be_empty }
      end
    end

    context 'when the organization has no top-level groups and no link' do
      it { is_expected.to be_empty }
    end
  end

  describe '.audit_scope' do
    before_all do
      create(:organization_linked_group, organization: organization, group: linked_group)
    end

    it 'scopes a linked-only organization to its linked group' do
      expect(described_class.audit_scope(organization)).to eq(linked_group)
    end
  end

  describe '.linked_organization_for' do
    let_it_be(:subgroup) { create(:group, parent: linked_group) }
    let_it_be(:project) { create(:project, group: linked_group) }

    # Reloaded, as examples move group rows with update_all.
    subject(:linked_organization) { described_class.linked_organization_for(Project.find(project.id)) }

    context 'when an organization links the root group of the project' do
      before_all do
        create(:organization_linked_group, organization: organization, group: linked_group)
      end

      it { is_expected.to eq(organization) }

      context 'when the project sits in a nested subgroup' do
        let_it_be(:project) { create(:project, group: create(:group, parent: subgroup)) }

        it { is_expected.to eq(organization) }
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(artifact_registry_linked_group: false)
        end

        it 'returns nil without reading the links' do
          expect(Organizations::LinkedGroup).not_to receive(:organization_id_linked_to)

          expect(linked_organization).to be_nil
        end
      end

      context 'when the feature flag is enabled for the linking organization only' do
        before do
          stub_feature_flags(artifact_registry_linked_group: organization)
        end

        it { is_expected.to eq(organization) }
      end

      context 'when the feature flag is enabled for another organization only' do
        before do
          stub_feature_flags(artifact_registry_linked_group: create(:organization))
        end

        it { is_expected.to be_nil }
      end

      context 'when the member sync of linked groups is off' do
        before do
          stub_organization_release(org_linked_group: false)
        end

        it { is_expected.to be_nil }
      end

      context 'when the linking organization has top-level groups of its own' do
        before_all do
          create(:group, organization: organization)
        end

        it { is_expected.to be_nil }
      end

      # A transfer moves the root group first and its projects later.
      context 'when the root group has moved into the linking organization ahead of the project' do
        before do
          Group.id_in(linked_group.id).update_all(organization_id: organization.id)
        end

        it { is_expected.to eq(organization) }

        context 'when the linking organization also has another top-level group' do
          before do
            create(:group, organization: organization)
          end

          it { is_expected.to be_nil }
        end
      end

      context 'when the root group has moved into another organization ahead of the project' do
        before do
          Group.id_in(linked_group.id).update_all(organization_id: create(:organization).id)
        end

        it { is_expected.to be_nil }
      end
    end

    context 'when the project is not in the default organization' do
      let_it_be(:project) { create(:project, group: create(:group, organization: organization)) }

      it 'returns nil without reading the links' do
        expect(Organizations::LinkedGroup).not_to receive(:organization_id_linked_to)

        expect(linked_organization).to be_nil
      end
    end

    context 'when the project is a personal project' do
      let_it_be(:project) { create(:project, organization: default_organization) }

      it { is_expected.to be_nil }
    end

    context 'when no organization links the root group of the project' do
      it { is_expected.to be_nil }

      it 'reads the root group from the root namespace the job request loads' do
        cold_project = Project.find(project.id)
        cold_project.root_namespace

        described_class.linked_organization_for(cold_project)

        expect(cold_project.association(:group)).not_to be_loaded
      end

      # Every job of an unlinked project pays this once the flag is on for any organization.
      context 'when the feature flag is enabled for another organization only' do
        before do
          stub_feature_flags(artifact_registry_linked_group: create(:organization))
        end

        it 'runs only the link lookup' do
          cold_project = Project.find(project.id)
          cold_project.root_namespace
          # Warms the flag and default organization caches on another instance, so cold_project stays cold.
          described_class.linked_organization_for(Project.find(project.id))

          recorder = ActiveRecord::QueryRecorder.new { described_class.linked_organization_for(cold_project) }

          expect(recorder.log).to contain_exactly(a_string_including('"organization_linked_groups"'))
        end
      end
    end
  end

  describe '.billing_organization_id' do
    subject(:billing_organization_id) do
      described_class.billing_organization_id(namespace.id, namespace.organization_id)
    end

    let(:namespace) { linked_group }

    context 'when the namespace is not in the default organization' do
      let(:other_organization) { create(:organization) }
      let(:namespace) { create(:group, organization: other_organization) }

      it { is_expected.to eq(other_organization.id) }
    end

    context 'when the namespace is in the default organization and an organization links it' do
      before_all do
        create(:organization_linked_group, organization: organization, group: linked_group)
      end

      it { is_expected.to eq(organization.id) }
    end

    context 'when the namespace is in the default organization and no organization links it' do
      it { is_expected.to eq(default_organization.id) }
    end
  end
end
