# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ArtifactRegistryRepository'], feature_category: :artifact_registry do
  include GraphqlHelpers
  using RSpec::Parameterized::TableSyntax

  subject { described_class }

  specify { expect(described_class.graphql_name).to eq('ArtifactRegistryRepository') }

  it { is_expected.to require_graphql_authorizations(:read_artifact_registry) }

  # No artifact connection here. It lives on ArtifactRegistryRepositoryDetails, so a listed
  # repository cannot fan out one Artifact Registry request per row.
  it 'exposes the list fields and the read fields the edit prefill needs' do
    is_expected.to have_graphql_fields(
      :id, :name, :format, :kind, :visibility, :artifacts_count, :downloads_count, :size_bytes,
      :created_at, :created_by, :updated_by, :last_updated_at, :description, :settings, :rpm_settings,
      :debian_settings, :user_permissions
    )
  end

  describe 'field types' do
    where(:field_name, :type_name) do
      'id'             | 'ID'
      'name'           | 'String'
      'format'         | 'ArtifactRegistryRepositoryFormat'
      'kind'           | 'ArtifactRegistryRepositoryKind'
      'visibility'     | 'ArtifactRegistryRepositoryVisibility'
      'artifactsCount' | 'BigInt'
      'downloadsCount' | 'BigInt'
      'sizeBytes'      | 'BigInt'
      'createdAt'      | 'Time'
      'createdBy'      | 'UserCore'
      'updatedBy'      | 'UserCore'
      'lastUpdatedAt'  | 'Time'
      'description'    | 'String'
      'settings'       | 'ArtifactRegistryRemoteSettings'
      'rpmSettings'    | 'ArtifactRegistryRpmSettings'
      'debianSettings' | 'ArtifactRegistryDebianSettings'
      'userPermissions' | 'ArtifactRegistryRepositoryPermissions'
    end

    with_them do
      it 'renders the field as the declared type' do
        expect(described_class.fields[field_name].type.unwrap.graphql_name).to eq(type_name)
      end
    end
  end

  it 'declares id non-null, because Artifact Registry returns an identifier for every repository' do
    expect(described_class.fields['id'].type).to be_non_null
  end

  it 'leaves lastUpdatedAt nullable, because a repository whose content never changed reports none' do
    expect(described_class.fields['lastUpdatedAt'].type).to be_nullable
  end

  it 'leaves settings nullable, because only a remote repository defines them' do
    expect(described_class.fields['settings'].type).to be_nullable
  end

  it 'leaves rpmSettings nullable, because only an RPM repository defines them' do
    expect(described_class.fields['rpmSettings'].type).to be_nullable
  end

  it 'leaves debianSettings nullable, because only a Debian repository defines them' do
    expect(described_class.fields['debianSettings'].type).to be_nullable
  end

  describe 'settings, rpmSettings, and debianSettings' do
    let_it_be(:organization) { create(:organization) }
    let_it_be(:other_organization) { create(:organization) }

    let(:signing_keys) { { 'signing_key_id' => 'key-a', 'signing_key_fingerprint' => 'A' * 40 } }
    let(:upstream) { { 'url' => 'https://upstream.test' } }
    let(:ctx) { { current_organization: organization, skip_type_authorization: [:read_artifact_registry] } }

    def repository(format:, settings:, kind: 'hosted', read_through: organization)
      ArtifactRegistry::RepositoryPresenter.new(
        ArtifactRegistry::Repository.new('format' => format, 'kind' => kind, 'settings' => settings),
        organization: read_through
      )
    end

    context 'when the flag is on for the organization' do
      before do
        stub_feature_flags(artifact_registry_go_debian_rpm: organization)
      end

      it 'returns the keys of an RPM repository in rpmSettings, not in settings', :aggregate_failures do
        rpm = repository(format: 'rpm', settings: signing_keys)

        expect(resolve_field(:rpm_settings, rpm, ctx: ctx)).to eq(signing_keys)
        expect(resolve_field(:settings, rpm, ctx: ctx)).to be_nil
      end

      it 'returns the upstream of any other format in settings, not in rpmSettings', :aggregate_failures do
        maven = repository(format: 'maven', kind: 'remote', settings: upstream)

        expect(resolve_field(:settings, maven, ctx: ctx)).to eq(upstream)
        expect(resolve_field(:rpm_settings, maven, ctx: ctx)).to be_nil
      end

      it 'returns the upstream of a remote RPM repository in settings, not in rpmSettings', :aggregate_failures do
        rpm = repository(format: 'rpm', kind: 'remote', settings: upstream)

        expect(resolve_field(:settings, rpm, ctx: ctx)).to eq(upstream)
        expect(resolve_field(:rpm_settings, rpm, ctx: ctx)).to be_nil
      end

      it 'returns the key of a Debian repository in debianSettings only', :aggregate_failures do
        debian = repository(format: 'debian', settings: signing_keys)

        expect(resolve_field(:debian_settings, debian, ctx: ctx)).to eq(signing_keys)
        expect(resolve_field(:rpm_settings, debian, ctx: ctx)).to be_nil
        expect(resolve_field(:settings, debian, ctx: ctx)).to be_nil
      end

      it 'returns null in debianSettings for an RPM repository' do
        expect(resolve_field(:debian_settings, repository(format: 'rpm', settings: signing_keys), ctx: ctx)).to be_nil
      end

      it 'returns null in debianSettings for a Debian repository that is not hosted' do
        debian = repository(format: 'debian', kind: 'virtual', settings: signing_keys)

        expect(resolve_field(:debian_settings, debian, ctx: ctx)).to be_nil
      end

      it 'returns null for an RPM repository Artifact Registry returned no settings for' do
        expect(resolve_field(:rpm_settings, repository(format: 'rpm', settings: {}), ctx: ctx)).to be_nil
      end

      where(:format, :field) do
        'rpm'    | :rpm_settings
        'debian' | :debian_settings
      end

      with_them do
        it 'checks the organization the repository was read through, not the current one' do
          signed = repository(format: format, settings: signing_keys, read_through: other_organization)

          expect(resolve_field(field, signed, ctx: ctx)).to be_nil
        end
      end

      it 'raises for a bare hosted RPM repository rather than checking the current organization' do
        bare = ArtifactRegistry::Repository.new('format' => 'rpm', 'kind' => 'hosted', 'settings' => signing_keys)

        expect { resolve_field(:rpm_settings, bare, ctx: ctx) }.to raise_error(NoMethodError, /organization/)
      end
    end

    context 'when the flag is on only for the organization a repository was read through' do
      before do
        stub_feature_flags(artifact_registry_go_debian_rpm: other_organization)
      end

      where(:format, :field) do
        'rpm'    | :rpm_settings
        'debian' | :debian_settings
      end

      with_them do
        it 'returns the keys' do
          signed = repository(format: format, settings: signing_keys, read_through: other_organization)

          expect(resolve_field(field, signed, ctx: ctx)).to eq(signing_keys)
        end
      end
    end

    context 'when the flag is off' do
      before do
        stub_feature_flags(artifact_registry_go_debian_rpm: false)
      end

      it 'returns null for both fields of an RPM repository', :aggregate_failures do
        rpm = repository(format: 'rpm', settings: signing_keys)

        expect(resolve_field(:rpm_settings, rpm, ctx: ctx)).to be_nil
        expect(resolve_field(:settings, rpm, ctx: ctx)).to be_nil
      end

      it 'returns null in debianSettings for a Debian repository' do
        debian = repository(format: 'debian', settings: signing_keys)

        expect(resolve_field(:debian_settings, debian, ctx: ctx)).to be_nil
      end
    end
  end

  it 'declares userPermissions non-null and names the flag whose off state nulls the parent', :aggregate_failures do
    field = described_class.fields['userPermissions']

    expect(field.type).to be_non_null
    expect(field.description).to include('artifact_registry_ui')
  end

  it 'marks every field experiment ahead of general availability' do
    expect(described_class.fields.values)
      .to all(have_attributes(deprecation_reason: a_string_including('Status: Experiment.')))
  end

  describe 'the connection type' do
    subject(:connection_type) { described_class.connection_type }

    it 'keeps the derived name while carrying the namespace permissions block', :aggregate_failures do
      expect(connection_type.graphql_name).to eq('ArtifactRegistryRepositoryConnection')
      expect(connection_type).to be < Types::ArtifactRegistry::RepositoryConnectionType
      expect(connection_type.fields.keys).to contain_exactly('edges', 'nodes', 'pageInfo', 'userPermissions')
    end

    it 'declares userPermissions non-null, typed as the namespace block, and experiment', :aggregate_failures do
      field = connection_type.fields['userPermissions']

      expect(field.type).to be_non_null
      expect(field.type.unwrap.graphql_name).to eq('ArtifactRegistryNamespacePermissions')
      expect(field.deprecation_reason).to include('Status: Experiment.')
      expect(field.description).to include('artifact_registry_ui')
    end
  end

  describe 'the format enum' do
    let(:enum) { described_class.fields['format'].type.unwrap }

    where(:artifact_registry_value, :graphql_value) do
      'docker' | 'DOCKER'
      'oci'    | 'OCI'
      'maven'  | 'MAVEN'
      'npm'    | 'NPM'
      'go'     | 'GO'
      'rpm'    | 'RPM'
      'debian' | 'DEBIAN'
    end

    with_them do
      it 'decodes the Artifact Registry format' do
        expect(enum.coerce_isolated_result(artifact_registry_value)).to eq(graphql_value)
      end
    end

    it 'declares no value outside the Artifact Registry contract' do
      expect(enum.values.keys).to contain_exactly('DOCKER', 'OCI', 'MAVEN', 'NPM', 'GO', 'RPM', 'DEBIAN')
    end
  end

  describe 'the kind enum' do
    let(:enum) { described_class.fields['kind'].type.unwrap }

    where(:artifact_registry_value, :graphql_value) do
      'hosted'  | 'HOSTED'
      'virtual' | 'VIRTUAL'
      'remote'  | 'REMOTE'
    end

    with_them do
      it 'decodes the Artifact Registry kind' do
        expect(enum.coerce_isolated_result(artifact_registry_value)).to eq(graphql_value)
      end
    end

    it 'declares no value outside the Artifact Registry contract' do
      expect(enum.values.keys).to contain_exactly('HOSTED', 'VIRTUAL', 'REMOTE')
    end
  end

  describe 'the visibility enum' do
    let(:enum) { described_class.fields['visibility'].type.unwrap }

    where(:artifact_registry_value, :graphql_value) do
      'private'  | 'PRIVATE'
      'internal' | 'INTERNAL'
      'public'   | 'PUBLIC'
    end

    with_them do
      it 'decodes the Artifact Registry visibility' do
        expect(enum.coerce_isolated_result(artifact_registry_value)).to eq(graphql_value)
      end
    end

    it 'declares no value outside the Artifact Registry contract' do
      expect(enum.values.keys).to contain_exactly('PRIVATE', 'INTERNAL', 'PUBLIC')
    end
  end
end
