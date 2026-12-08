# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sources::Workday, feature_category: :value_stream_management do
  let(:integration) { build(:workday_integration) }
  let(:client) { instance_double(described_class::Client) }
  let(:people_entries) { report_entries('people_report.json') }
  let(:unit_entries) { report_entries('workforce_units_report.json') }

  subject(:source) { described_class.new(integration) }

  before do
    allow(described_class::Client).to receive(:new)
      .with(integration, timeout: 5.minutes, total_timeout: nil).and_return(client)
    allow(client).to receive(:authenticate)
    allow(client).to receive(:report_entries).with(integration.people_report_url) { people_entries }
    allow(client).to receive(:report_entries).with(integration.workforce_units_report_url) { unit_entries }
  end

  def report_entries(file)
    Gitlab::Json::SafeParser.parse(fixture_file("workforce/workday/#{file}", dir: 'ee'))['Report_Entry']
  end

  def probe(report, status, missing_columns = [])
    Workforce::Sources::ReportProbe.new(report: report, status: status, missing_columns: missing_columns)
  end

  it { is_expected.to be_a(Workforce::Sources::Base) }

  it 'passes the timeouts to the client' do
    expect(described_class::Client).to receive(:new)
      .with(integration, timeout: 15.seconds, total_timeout: 20.seconds).and_return(client)

    described_class.new(integration, timeout: 15.seconds, total_timeout: 20.seconds).probe
  end

  describe '#probe' do
    subject(:probes) { source.probe }

    it 'accepts reports whose columns are left out of some rows' do
      expect(probes).to eq([probe(:people, :ok), probe(:workforce_units, :ok)])
    end

    context 'when columns are missing from every row' do
      let(:people_entries) { [{ 'Worker_ID' => '1', 'Full_Name' => 'A' }, { 'Worker_ID' => '2', 'Extra' => 'x' }] }
      let(:unit_entries) { [{ 'Org_ID' => 'A', 'Org_Name' => 'A', 'Superior_Org_ID' => 'B' }] }

      it 'names every missing column of each report' do
        expect(probes).to eq([
          probe(:people, :missing_columns, %w[Work_Email Supervisory_Org_ID]),
          probe(:workforce_units, :missing_columns, %w[Manager_ID])
        ])
      end
    end

    context 'when a column is renamed' do
      let(:people_entries) { super().map { |entry| entry.transform_keys('Worker_ID' => 'Employee_ID') } }

      it 'reports the expected column as missing' do
        expect(probes.first).to eq(probe(:people, :missing_columns, %w[Worker_ID]))
      end
    end

    context 'when a report has no rows' do
      let(:unit_entries) { [] }

      it 'reports it as empty and still checks the other report' do
        expect(probes).to eq([probe(:people, :ok), probe(:workforce_units, :empty)])
      end
    end

    context 'when the entries are not rows' do
      let(:people_entries) { ['Worker_ID', 1, nil] }

      it 'reports every column as missing' do
        expect(probes.first).to eq(probe(:people, :missing_columns, described_class::PEOPLE_COLUMNS.values))
      end
    end

    describe 'client errors' do
      using RSpec::Parameterized::TableSyntax

      where(:error, :status) do
        Workforce::Sources::Base::AuthenticationError  | :authentication_failed
        Workforce::Sources::Base::UnreachableError     | :unreachable
        Workforce::Sources::Base::InvalidResponseError | :invalid_format
        Workforce::Sources::Base::ResponseTooLargeError | :too_large
      end

      with_them do
        it 'reports the outcome for that report only' do
          allow(client).to receive(:report_entries).with(integration.people_report_url).and_raise(error)

          expect(probes).to eq([probe(:people, status), probe(:workforce_units, :ok)])
        end
      end
    end

    describe 'token errors' do
      using RSpec::Parameterized::TableSyntax

      where(:error, :status) do
        Workforce::Sources::Base::AuthenticationError  | :authentication_failed
        Workforce::Sources::Base::UnreachableError     | :unreachable
        Workforce::Sources::Base::InvalidResponseError | :invalid_format
      end

      with_them do
        it 'reports the outcome once and does not fetch the reports', :aggregate_failures do
          allow(client).to receive(:authenticate).and_raise(error)

          expect(client).not_to receive(:report_entries)
          expect(probes).to eq([probe(:token, status)])
        end
      end
    end
  end

  describe '#people' do
    subject(:people) { source.people }

    it { is_expected.to be_a(Enumerator::Lazy) }

    it 'maps every row to a person', :aggregate_failures do
      expect(people.to_a.size).to eq(23)
      expect(people.first).to eq(Workforce::Sources::PersonRow.new(
        row_number: 1, external_id: '100001', email: 'arivera@example.com', unit_external_id: 'SUP_ORG_0001'
      ))
    end

    it 'keeps identifiers as text and the email as sent', :aggregate_failures do
      rows = people.index_by(&:external_id)

      expect(rows).to include('C-200001')
      expect(rows['100011'].email).to eq('ZMartin@Example.com')
      expect(rows['100005'].email).to be_nil
    end

    context 'with values that are not plain text' do
      let(:people_entries) do
        [
          'not a row',
          { 'Worker_ID' => 7, 'Full_Name' => 'Ada', 'Work_Email' => "  a\u0000da@example.com  ",
            'Supervisory_Org_ID' => { 'id' => 'A' }, 'Salary' => '1' }
        ]
      end

      it 'ignores extra columns, nested values, NUL bytes and entries that are not rows' do
        expect(people.to_a).to eq([
          Workforce::Sources::PersonRow.new(
            row_number: 2, external_id: '7', email: 'ada@example.com', unit_external_id: nil
          )
        ])
      end
    end

    context 'when a column was renamed after setup' do
      let(:people_entries) { super().map { |entry| entry.transform_keys('Worker_ID' => 'Employee_ID') } }

      it 'raises an error that names the report and the column', :aggregate_failures do
        expect { people }.to raise_error(Workforce::Sources::Base::MissingColumnsError) do |error|
          expect(error.report).to eq(:people)
          expect(error.columns).to eq(%w[Worker_ID])
        end
      end
    end

    context 'when the report has no rows' do
      let(:people_entries) { [] }

      it 'raises an error that names the report' do
        expect { people }.to raise_error(Workforce::Sources::Base::EmptyReportError) do |error|
          expect(error.report).to eq(:people)
        end
      end
    end

    it 'lets a client error through' do
      allow(client).to receive(:report_entries).and_raise(Workforce::Sources::Base::UnreachableError)

      expect { people }.to raise_error(Workforce::Sources::Base::UnreachableError)
    end
  end

  describe '#workforce_units' do
    subject(:units) { source.workforce_units.index_by(&:external_id) }

    it 'maps every row to a workforce unit', :aggregate_failures do
      expect(units.size).to eq(10)
      expect(units['SUP_ORG_0004']).to eq(Workforce::Sources::UnitRow.new(
        row_number: 4, external_id: 'SUP_ORG_0004', name: 'Platform Runtime (Jo Tanaka)',
        parent_external_id: 'SUP_ORG_0003', manager_external_ids: %w[100004]
      ))
    end

    it 'leaves the parent of the root empty' do
      expect(units['SUP_ORG_0001'].parent_external_id).to be_nil
    end

    it 'returns every manager in every shape the report uses', :aggregate_failures do
      expect(units['SUP_ORG_0001'].manager_external_ids).to eq(%w[100001])
      expect(units['SUP_ORG_0002'].manager_external_ids).to eq(%w[100002])
      expect(units['SUP_ORG_0003'].manager_external_ids).to eq([])
      expect(units['SUP_ORG_0005'].manager_external_ids).to eq(%w[100012 100009])
    end

    context 'with manager values that are not plain text' do
      let(:unit_entries) do
        [{ 'Org_ID' => 'A', 'Org_Name' => 'A', 'Superior_Org_ID' => 'B',
           'Manager_ID' => ['1', '', nil, { 'id' => '2' }, 3] }]
      end

      it 'keeps only the text values' do
        expect(units['A'].manager_external_ids).to eq(%w[1 3])
      end
    end

    context 'when the report has no rows' do
      let(:unit_entries) { [] }

      it 'raises an error that names the report' do
        expect { source.workforce_units }.to raise_error(Workforce::Sources::Base::EmptyReportError) do |error|
          expect(error.report).to eq(:workforce_units)
        end
      end
    end

    context 'when a column is missing from every row' do
      let(:unit_entries) { [{ 'Org_ID' => 'A', 'Org_Name' => 'A', 'Superior_Org_ID' => 'B' }] }

      it 'raises an error that names the report and the column', :aggregate_failures do
        expect { source.workforce_units }.to raise_error(Workforce::Sources::Base::MissingColumnsError) do |error|
          expect(error.report).to eq(:workforce_units)
          expect(error.columns).to eq(%w[Manager_ID])
        end
      end
    end
  end
end
