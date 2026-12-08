# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistry'], feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistry') }

  it { is_expected.to require_graphql_authorizations(:read_artifact_registry) }

  it 'exposes the namespace UUID, slug, status, creation time, suspension date, the permissions block, statistics, ' \
    'RPM keys, and Debian keys' do
    is_expected.to have_graphql_fields(:id, :slug, :status, :created_at, :suspension_date, :user_permissions,
      :statistics, :rpm_signing_keys, :rpm_signing_key, :debian_signing_keys)
  end

  describe 'field types' do
    # slug and createdAt are nullable so the unknown 404 state renders without an
    # InvalidNullError; status and id are non-null because every resolved path sets them.
    where(:field_name, :type_name, :nullable) do
      'id'                | 'ID'                                         | false
      'slug'              | 'String'                                     | true
      'status'            | 'String'                                     | false
      'createdAt'         | 'Time'                                       | true
      'suspensionDate'    | 'Date'                                       | true
      'userPermissions'   | 'ArtifactRegistryNamespacePermissions'       | false
      'statistics'        | 'ArtifactRegistryNamespaceStatistics'        | true
      'rpmSigningKeys'    | 'ArtifactRegistryRpmSigningKeyConnection'    | true
      'rpmSigningKey'     | 'ArtifactRegistryRpmSigningKey'              | true
      'debianSigningKeys' | 'ArtifactRegistryDebianSigningKeyConnection' | true
    end

    with_them do
      it 'renders the field with the declared type and nullability', :aggregate_failures do
        field = described_class.fields[field_name]

        expect(field.type.unwrap.graphql_name).to eq(type_name)
        expect(field.type.non_null?).to eq(!nullable)
      end
    end
  end

  it 'resolves the user permissions block through the namespace details read, marked experiment',
    :aggregate_failures do
    field = described_class.fields['userPermissions']

    expect(field.resolver).to eq(Resolvers::ArtifactRegistry::NamespacePermissionsResolver)
    expect(field.deprecation_reason).to include('Status: Experiment.')
    expect(field.description).to include('artifact_registry_ui')
  end

  it 'resolves the RPM keys through their resolver, capped at one page of the AR key limit', :aggregate_failures do
    field = described_class.fields['rpmSigningKeys']

    expect(field.resolver).to eq(Resolvers::ArtifactRegistry::RpmSigningKeysResolver)
    expect(field.max_page_size).to eq(ArtifactRegistry::PaginatesLists::MAX_PAGE_SIZE)
    expect(field.description).to include('artifact_registry_go_debian_rpm')
  end

  it 'resolves one RPM key through its resolver, marked experiment', :aggregate_failures do
    field = described_class.fields['rpmSigningKey']

    expect(field.resolver).to eq(Resolvers::ArtifactRegistry::RpmSigningKeyResolver)
    expect(field.deprecation_reason).to include('Status: Experiment.')
    expect(field.description).to include('artifact_registry_go_debian_rpm')
  end

  it 'resolves the Debian keys through their resolver, capped at one page of the AR key limit',
    :aggregate_failures do
    field = described_class.fields['debianSigningKeys']

    expect(field.resolver).to eq(Resolvers::ArtifactRegistry::DebianSigningKeysResolver)
    expect(field.max_page_size).to eq(ArtifactRegistry::PaginatesLists::MAX_PAGE_SIZE)
    expect(field.description).to include('artifact_registry_go_debian_rpm')
  end

  describe '#suspension_date' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:current_user) { create(:organization_user, organization: organization).user }
    let_it_be_with_reload(:mapping) { create(:artifact_registry_namespace_mapping, organization: organization) }

    let(:registry) do
      ::ArtifactRegistry::RegistryPresenter.new(
        ::ArtifactRegistry::NamespaceMapping::Registry.new(ar_namespace_id: mapping.ar_namespace_id, status: 'active'),
        organization: organization
      )
    end

    subject(:suspension_date) { resolve_field(:suspension_date, registry, current_user: current_user) }

    around do |example|
      travel_to(Time.utc(2026, 12, 3, 12)) { example.run }
    end

    where(:stored_date, :driver_enabled, :expected) do
      nil                    | true  | nil
      Date.new(2026, 12, 17) | true  | Date.new(2026, 12, 17)
      Date.new(2026, 12, 4)  | true  | Date.new(2026, 12, 4)
      Date.new(2026, 12, 3)  | true  | nil
      Date.new(2026, 11, 30) | true  | nil
      Date.new(2026, 12, 17) | false | nil
    end

    with_them do
      before do
        mapping.update!(suspension_date: stored_date)
        stub_feature_flags(artifact_registry_billing_state_driver: driver_enabled ? organization : false)
      end

      it { is_expected.to eq(expected) }
    end

    context 'when the driver flag is enabled for another organization only' do
      before do
        mapping.update!(suspension_date: Date.new(2026, 12, 17))
        stub_feature_flags(artifact_registry_billing_state_driver: create(:organization))
      end

      it { is_expected.to be_nil }
    end

    context 'when the clock is still the previous day in UTC but the next day locally' do
      around do |example|
        Time.use_zone('Pacific/Auckland') { example.run }
      end

      before do
        # The outer around already holds a travel_to block, and travel_to refuses a nested block.
        travel_to(Time.utc(2026, 12, 3, 23))
        mapping.update!(suspension_date: Date.new(2026, 12, 4))
        stub_feature_flags(artifact_registry_billing_state_driver: organization)
      end

      it 'compares against the UTC day' do
        is_expected.to eq(Date.new(2026, 12, 4))
      end
    end
  end

  it 'keeps status a String rather than an enum so unrecognized values reach the response' do
    expect(described_class.fields['status'].type.unwrap).to eq(GraphQL::Types::String)
  end
end
