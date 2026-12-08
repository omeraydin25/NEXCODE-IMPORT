# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Integrations::Workday, feature_category: :value_stream_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }

  subject(:integration) { build(:workday_integration, group: group) }

  describe 'validations' do
    it { is_expected.to be_valid }

    %i[people_report_url workforce_units_report_url token_url client_id client_secret refresh_token].each do |field|
      it { is_expected.to validate_presence_of(field) }
    end

    context 'when inactive' do
      before do
        integration.active = false
      end

      it { is_expected.not_to validate_presence_of(:people_report_url) }
      it { is_expected.not_to validate_presence_of(:client_secret) }
    end

    describe 'URLs' do
      using RSpec::Parameterized::TableSyntax

      where(:field, :url, :valid) do
        :people_report_url          | 'https://workday.example.com/people' | true
        :people_report_url          | 'http://workday.example.com/people'  | false
        :people_report_url          | 'https://localhost/people'           | false
        :people_report_url          | 'https://192.168.1.1/people'         | false
        :people_report_url          | 'not a url'                          | false
        :workforce_units_report_url | 'http://workday.example.com/units'   | false
        :workforce_units_report_url | 'https://127.0.0.1/units'            | false
        :token_url                  | 'http://workday.example.com/token'   | false
        :token_url                  | 'https://10.0.0.1/token'             | false
      end

      with_them do
        it 'accepts only public HTTPS URLs' do
          integration.public_send(:"#{field}=", url)

          expect(integration.valid?).to eq(valid)
        end
      end
    end

    describe 'level' do
      it 'is invalid on a subgroup' do
        subgroup_integration = build(:workday_integration, group: subgroup)

        expect(subgroup_integration).not_to be_valid
        expect(subgroup_integration.errors[:group]).to include('must be a top level Group')
      end

      it 'is invalid on a project' do
        project_integration = build(:workday_integration, group: nil, project: build(:project, group: group))

        expect(project_integration).not_to be_valid
        expect(project_integration.errors[:group]).to include("can't be blank")
      end
    end
  end

  describe 'secret fields' do
    it { expect(integration.secret_fields).to contain_exactly('client_secret', 'refresh_token') }

    it 'does not expose secrets through the API field names' do
      expect(integration.api_field_names).not_to include('client_secret', 'refresh_token')
    end

    it 'stores every field encrypted', :aggregate_failures do
      integration.save!

      raw = described_class.where(id: integration.id).pick(:encrypted_properties)

      expect(raw).not_to include('workday-client-secret', 'workday-refresh-token', 'workday.example.com')
      expect(integration.reload.client_secret).to eq('workday-client-secret')
    end

    context 'when a URL changes' do
      before do
        integration.save!
      end

      it 'requires the secrets to be entered again', :aggregate_failures do
        integration.token_url = 'https://other.example.com/token'

        expect(integration).not_to be_valid
        expect(integration.client_secret).to be_nil
        expect(integration.refresh_token).to be_nil
      end

      it 'keeps the secrets entered with the change' do
        integration.token_url = 'https://other.example.com/token'
        integration.client_secret = 'new-secret'
        integration.refresh_token = 'new-token'

        expect(integration).to be_valid
      end
    end
  end

  describe '.available_for_group?' do
    before do
      stub_licensed_features(workforce_hierarchies: true)
    end

    it { expect(described_class.available_for_group?(group)).to be(true) }
    it { expect(described_class.available_for_group?(subgroup)).to be(false) }

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(workday_integration: false)
      end

      it { expect(described_class.available_for_group?(group)).to be(false) }
    end

    context 'when the feature flag is enabled for another group' do
      before do
        stub_feature_flags(workday_integration: create(:group))
      end

      it { expect(described_class.available_for_group?(group)).to be(false) }
    end

    context 'when the licensed feature is not available' do
      before do
        stub_licensed_features(workforce_hierarchies: false)
      end

      it { expect(described_class.available_for_group?(group)).to be(false) }
    end
  end

  describe 'propagation' do
    let_it_be(:workday_integration) { create(:workday_integration, group: group) }

    it { expect(integration).not_to be_propagatable }

    it 'is not copied to new subgroups and projects', :aggregate_failures do
      new_subgroup = create(:group, parent: group)
      project = create(:project, group: group)

      expect(Integration.create_from_default_integrations(new_subgroup, :group_id)).to eq(0)
      expect(Integration.create_from_default_integrations(project, :project_id)).to eq(0)
      expect(described_class.count).to eq(1)
    end

    it 'is not propagated to existing subgroups and projects' do
      create(:project, group: subgroup)

      expect(Integrations::PropagateService).not_to receive(:new)

      PropagateIntegrationWorker.new.perform(workday_integration.id)
    end
  end

  describe '.find_for_group' do
    let_it_be(:other_integration) { create(:workday_integration, group: create(:group)) }

    it 'is nil without a saved integration for the group' do
      expect(described_class.find_for_group(group)).to be_nil
    end

    it 'returns the saved integration of the group, even when it is not active' do
      saved_integration = create(:workday_integration, group: group, active: false)

      expect(described_class.find_for_group(group)).to eq(saved_integration)
    end
  end

  describe '#delete_workforce_hierarchy' do
    it 'deletes the workforce hierarchy of the group and its people', :aggregate_failures do
      saved_integration = create(:workday_integration, group: group)
      hierarchy = create(:workforce_hierarchy, group: group, integration: saved_integration)
      person = create(:workforce_person, hierarchy: hierarchy)

      saved_integration.delete_workforce_hierarchy

      expect(Workforce::Hierarchy.where(id: hierarchy.id)).to be_empty
      expect(Workforce::Person.where(id: person.id)).to be_empty
    end
  end

  describe '#testable?' do
    it { is_expected.to be_testable }
  end

  describe '#test' do
    let(:source) { instance_double(Workforce::Sources::Workday, probe: probes) }
    let(:probes) { [probe(:people, :ok), probe(:workforce_units, :ok)] }

    subject(:result) { integration.test(nil) }

    before do
      allow(Workforce::Sources::Workday).to receive(:new)
        .with(integration, total_timeout: 20.seconds).and_return(source)
    end

    def probe(report, status, missing_columns = [])
      Workforce::Sources::ReportProbe.new(report: report, status: status, missing_columns: missing_columns)
    end

    it { is_expected.to eq(success: true, result: '') }

    describe 'failures' do
      using RSpec::Parameterized::TableSyntax

      where(:report, :status, :message) do
        :people          | :authentication_failed | 'Workday rejected the credentials for the people report.'
        :people          | :unreachable           | 'Could not connect to Workday for the people report.'
        :people          | :invalid_format        | 'The people report is not in the expected format.'
        :people          | :too_large             | 'The people report is larger than 32 MiB.'
        :people          | :empty                 | 'The people report returned no rows.'
        :workforce_units | :authentication_failed | 'Workday rejected the credentials for the workforce units report.'
        :workforce_units | :unreachable           | 'Could not connect to Workday for the workforce units report.'
        :workforce_units | :invalid_format        | 'The workforce units report is not in the expected format.'
        :workforce_units | :too_large             | 'The workforce units report is larger than 32 MiB.'
        :workforce_units | :empty                 | 'The workforce units report returned no rows.'
        :token           | :authentication_failed | 'Workday rejected the client ID, client secret, or refresh token.'
        :token           | :unreachable           | 'Could not connect to the Workday token URL.'
        :token           | :invalid_format        |
          'The response from the Workday token URL is not in the expected format.'
      end

      with_them do
        let(:probes) { [probe(report, status)] }

        it { is_expected.to eq(success: false, result: message) }
      end
    end

    context 'when a probe has a status without a message' do
      where(:report) { [:people, :workforce_units, :token] }

      with_them do
        let(:probes) { [probe(report, :unknown)] }

        it 'raises an error' do
          expect { result }.to raise_error(ArgumentError, 'unknown probe status: unknown')
        end
      end
    end

    context 'when columns are missing from both reports' do
      let(:probes) do
        [
          probe(:people, :missing_columns, %w[Work_Email Supervisory_Org_ID]),
          probe(:workforce_units, :missing_columns, %w[Manager_ID])
        ]
      end

      it 'names every missing column and its report' do
        expect(result).to eq(
          success: false,
          result: 'The people report is missing these columns: Work_Email, Supervisory_Org_ID. ' \
            'The workforce units report is missing these columns: Manager_ID.'
        )
      end
    end

    context 'when only one report fails' do
      let(:probes) { [probe(:people, :ok), probe(:workforce_units, :unreachable)] }

      it 'reports only that report' do
        expect(result[:result]).to eq('Could not connect to Workday for the workforce units report.')
      end
    end

    context 'when the integration is not active' do
      before do
        integration.active = false
      end

      it { is_expected.to eq(success: true, result: '') }

      it 'does not contact Workday when a URL is not HTTPS', :aggregate_failures do
        integration.token_url = 'http://workday.example.com/token'

        expect(Workforce::Sources::Workday).not_to receive(:new)

        expect(result).to eq(success: false, result: 'Token url is blocked: Only allowed schemes are https')
      end

      it 'does not contact Workday when a field is blank', :aggregate_failures do
        integration.client_id = nil

        expect(Workforce::Sources::Workday).not_to receive(:new)

        expect(result).to eq(success: false, result: "Client can't be blank")
      end

      it 'can still be saved with blank fields' do
        integration.client_id = nil
        integration.test(nil)

        expect(integration).to be_valid
      end
    end

    context 'when a URL changed and the secrets were not entered again' do
      before do
        integration.save!
        integration.token_url = 'https://other.example.com/token'
      end

      it 'does not contact Workday', :aggregate_failures do
        expect(Workforce::Sources::Workday).not_to receive(:new)

        expect(result[:success]).to be(false)
        expect(result[:result]).to include("Client secret can't be blank", "Refresh token can't be blank")
      end
    end
  end

  describe '.supported_events' do
    it { expect(described_class.supported_events).to be_empty }
  end

  describe '.active_for_groups' do
    it 'returns the active integrations' do
      active_integration = create(:workday_integration, group: group)
      create(:workday_integration, group: create(:group), active: false)

      expect(described_class.active_for_groups).to contain_exactly(active_integration)
    end
  end

  describe '.active_group_ids' do
    it 'returns the IDs of the groups that have an active integration' do
      inactive_group = create(:group)
      create(:workday_integration, group: group)
      create(:workday_integration, group: inactive_group, active: false)
      create(:workday_integration, group: create(:group))

      expect(described_class.active_group_ids([group, inactive_group, create(:group)])).to contain_exactly(group.id)
    end
  end
end
