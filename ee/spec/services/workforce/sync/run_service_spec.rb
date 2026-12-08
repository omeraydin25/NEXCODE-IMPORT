# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::Sync::RunService, feature_category: :value_stream_management do
  let_it_be(:group) { create(:group) }
  let_it_be(:alex) { create(:user, email: 'alex.rivera@example.com', developer_of: group) }
  let_it_be(:sam) { create(:user, email: 'sam.okafor@example.com', developer_of: group) }
  let_it_be_with_reload(:hierarchy) { create(:workforce_hierarchy, group: group) }

  let(:row_class) { Struct.new(:row_number, :external_id, :email, :unit_external_id, keyword_init: true) }
  let(:rows) do
    [
      row(1, '100001', 'Alex.Rivera@example.com'),
      row(2, '100002', 'sam.okafor@example.com'),
      row(3, nil, 'nobody@example.com')
    ]
  end

  let(:unit_row_class) do
    Struct.new(:row_number, :external_id, :name, :parent_external_id, :manager_external_ids, keyword_init: true)
  end

  let(:unit_rows) do
    [
      unit_row(1, 'SUP_ORG_0001', nil, ['100001']),
      unit_row(2, 'SUP_ORG_0002', 'SUP_ORG_0001', ['100002'])
    ]
  end

  let(:source_class) { Struct.new(:people, :workforce_units) }

  def row(row_number, external_id, email)
    row_class.new(row_number: row_number, external_id: external_id, email: email, unit_external_id: 'SUP_ORG_0001')
  end

  def unit_row(row_number, external_id, parent, managers = [])
    unit_row_class.new(row_number: row_number, external_id: external_id, name: "Unit #{external_id}",
      parent_external_id: parent, manager_external_ids: managers)
  end

  def failing_source(error)
    source_class.new(rows, unit_rows).tap { |source| allow(source).to receive(:people).and_raise(error) }
  end

  def run(people_rows = rows, workforce_unit_rows = unit_rows)
    described_class.new(hierarchy, source: source_class.new(people_rows, workforce_unit_rows)).execute
  end

  def units
    Workforce::Unit.in_hierarchy(hierarchy).order(:external_xid)
      .map { |unit| [unit.external_xid, unit.parent_external_xid, unit.manager_external_xid] }
  end

  def memberships
    Workforce::UnitMembership.in_hierarchy(hierarchy).includes(:person, :unit)
      .map { |membership| [membership.person.external_xid, membership.unit.external_xid] }
  end

  def people
    Workforce::Person.in_hierarchy(hierarchy).order(:external_xid).pluck(:id, :external_xid, :user_id)
  end

  describe '#execute' do
    context 'with a valid report' do
      it 'writes the people, the defects and the status', :freeze_time, :aggregate_failures do
        result = run

        expect(result).to be_success
        expect(people.map { |_, *attributes| attributes }).to eq(
          [['100001', alex.id], ['100002', sam.id]]
        )
        expect(Workforce::SyncDefect.in_hierarchy(hierarchy).pluck(:reason, :row_number))
          .to contain_exactly(['missing_identifier', 3])
        expect(hierarchy.reload).to have_attributes(last_sync_status: 'success', last_successful_sync_at: Time.current)
        expect(result.payload).to include(people_count: 3, invalid: 1, matched: 2, unmatched: 0, defects: 1,
          people_joined: 2, people_changed: 0, people_left: 0)
      end

      it 'writes the units and the memberships', :aggregate_failures do
        result = run

        expect(units).to eq([['SUP_ORG_0001', nil, '100001'], %w[SUP_ORG_0002 SUP_ORG_0001 100002]])
        expect(memberships).to contain_exactly(%w[100001 SUP_ORG_0001], %w[100002 SUP_ORG_0001])
        expect(result.payload).to include(units_count: 2, units_joined: 2, units_changed: 0, units_left: 0,
          memberships_count: 2, memberships_joined: 2, memberships_changed: 0, memberships_left: 0)
      end

      it 'changes nothing on a second run with the same report', :aggregate_failures do
        run
        before = Workforce::Person.in_hierarchy(hierarchy).order(:id).pluck(:id, :updated_at)

        result = run

        expect(Workforce::Person.in_hierarchy(hierarchy).order(:id).pluck(:id, :updated_at)).to eq(before)
        expect(result.payload).to include(people_joined: 0, people_changed: 0, people_left: 0, units_joined: 0,
          units_changed: 0, units_left: 0, memberships_joined: 0, memberships_changed: 0, memberships_left: 0)
      end

      it 'writes in the order of the epic, so no statement points at a missing row or cascades' do
        steps = []
        step_names = %i[upsert remove]
        [Workforce::Sync::UnitWriter, Workforce::Sync::PeopleWriter, Workforce::Sync::MembershipWriter].each do |writer|
          allow_next_instance_of(writer) do |instance|
            step_names.each do |step|
              allow(instance).to receive(step).and_wrap_original do |original|
                steps << [writer.name.demodulize, step]
                original.call
              end
            end
          end
        end

        run

        expect(steps).to eq([
          %w[UnitWriter upsert], %w[PeopleWriter upsert], %w[MembershipWriter upsert],
          %w[MembershipWriter remove], %w[PeopleWriter remove], %w[UnitWriter remove]
        ].map { |name, step| [name, step.to_sym] })
      end

      it 'removes the people, units and memberships that left the reports', :aggregate_failures do
        run

        result = run([row(1, '100001', 'alex.rivera@example.com')], [unit_row(1, 'SUP_ORG_0001', nil, ['100001'])])

        expect(people.map { |_, xid, _| xid }).to eq(%w[100001])
        expect(units).to eq([['SUP_ORG_0001', nil, '100001']])
        expect(memberships).to eq([%w[100001 SUP_ORG_0001]])
        expect(result.payload).to include(people_left: 1, units_left: 1, memberships_left: 1)
      end

      it 'unlinks a user who left the root group and keeps the person', :aggregate_failures do
        run
        group.members.find_by(user: sam).destroy!

        result = run

        expect(people.map { |_, *attributes| attributes }).to eq([['100001', alex.id], ['100002', nil]])
        expect(result.payload).to include(matched: 1, unmatched: 1, people_changed: 1, people_left: 0)
      end

      it 'records unit and membership defects' do
        run(rows + [row(4, '100004', 'new@example.com').tap { |r| r.unit_external_id = 'SUP_ORG_9999' }],
          unit_rows + [unit_row(3, 'SUP_ORG_0003', 'SUP_ORG_8888')])

        expect(Workforce::SyncDefect.in_hierarchy(hierarchy).pluck(:subject_kind, :reason, :external_xid))
          .to contain_exactly(
            ['person', 'missing_identifier', nil],
            %w[workforce_unit parent_not_found SUP_ORG_0003],
            %w[membership unit_not_found 100004]
          )
      end

      it 'logs identifiers and counts only' do
        allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
        expect(Gitlab::AppJsonLogger).to receive(:info)
          .with(hash_including('message' => 'Workforce hierarchy sync finished')) do |payload|
            expect(payload).to include('outcome' => 'success', 'hierarchy_id' => hierarchy.id, 'people_count' => 3,
              'started_at' => be_present, 'finished_at' => be_present)
            expect(payload.values.map(&:to_s))
              .to all(satisfy { |value| value.exclude?('@') && value.exclude?('100001') })
          end

        run
      end
    end

    context 'when the run is rejected' do
      using RSpec::Parameterized::TableSyntax

      where(:case_name, :bad_source, :reason, :failed_report) do
        'the source rejects the credentials' | ref(:rejected_source)        | :source_failed  | nil
        'the source is unreachable'          | ref(:unreachable_source)     | :source_failed  | nil
        'the source finds the report empty'  | ref(:empty_report_source)    | :report_empty   | 'people'
        'the source misses a column'         | ref(:missing_column_source)  | :report_invalid | 'people'
        'the report breaks contract'         | ref(:long_id_source)         | :report_invalid | 'people'
        'the units report breaks contract'   | ref(:long_unit_id_source)    | :report_invalid | 'workforce_units'
        'the report is empty'                | ref(:empty_source)           | :report_empty   | 'people'
        'every row is invalid'               | ref(:all_invalid_source)     | :report_empty   | 'people'
        'the units report is empty'          | ref(:empty_units_source)     | :report_empty   | 'workforce_units'
        'every unit row is invalid'          | ref(:all_invalid_units)      | :report_empty   | 'workforce_units'
      end

      let(:rejected_source) { failing_source(Workforce::Sources::Base::AuthenticationError) }
      let(:unreachable_source) { failing_source(Workforce::Sources::Base::UnreachableError) }
      let(:empty_report_source) { failing_source(Workforce::Sources::Base::EmptyReportError.new(:people)) }
      let(:missing_column_source) do
        failing_source(Workforce::Sources::Base::MissingColumnsError.new(:people, ['Worker_ID']))
      end

      let(:long_id_source) { source_class.new([row(1, '1' * 256, 'long@example.com')], unit_rows) }
      let(:long_unit_id_source) { source_class.new(rows, [unit_row(1, 'S' * 256, nil)]) }
      let(:empty_source) { source_class.new([], unit_rows) }
      let(:empty_units_source) { source_class.new(rows, []) }
      let(:all_invalid_source) do
        source_class.new(rows.map { |r| r.dup.tap { |copy| copy.external_id = nil } }, unit_rows)
      end

      let(:all_invalid_units) do
        source_class.new(rows, unit_rows.map { |r| r.dup.tap { |copy| copy.name = nil } })
      end

      with_them do
        it 'keeps the people, units, memberships and defects of the last good run', :aggregate_failures do
          run
          stored = [people, units, memberships]
          stored_defects = Workforce::SyncDefect.in_hierarchy(hierarchy).pluck(:reason, :row_number)
          allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
          expect(Gitlab::AppJsonLogger).to receive(:info)
            .with(hash_including('outcome' => 'failed', 'failure_reason' => reason.to_s)) do |payload|
              expect(payload['failed_report']).to eq(failed_report)
            end

          result = described_class.new(hierarchy, source: bad_source).execute

          expect(result.reason).to eq(reason)
          expect([people, units, memberships]).to eq(stored)
          expect(Workforce::SyncDefect.in_hierarchy(hierarchy).pluck(:reason, :row_number)).to eq(stored_defects)
          expect(hierarchy.reload).to have_attributes(last_sync_status: 'failed', last_sync_failure_reason: reason.to_s)
        end
      end
    end

    it 'logs only the class of a source error' do
      allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
      expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including('outcome' => 'failed')) do |payload|
        expect(payload[Labkit::Fields::ERROR_TYPE]).to eq('Workforce::Sources::Base::MissingColumnsError')
        expect(payload.values.join).not_to include('Worker_ID')
      end

      described_class.new(hierarchy,
        source: failing_source(Workforce::Sources::Base::MissingColumnsError.new(:people, ['Worker_ID']))).execute
    end

    context 'when the source raises an error that is not its own' do
      it 'raises the error and keeps the people and the status of the last good run', :aggregate_failures do
        run
        stored_people = people
        source = source_class.new.tap { |s| allow(s).to receive(:people).and_raise(Timeout::Error) }

        expect { described_class.new(hierarchy, source: source).execute }.to raise_error(Timeout::Error)
        expect(people).to eq(stored_people)
        expect(hierarchy.reload.last_sync_status).to eq('success')
      end

      it 'raises an error of the units report before any write' do
        run
        stored_units = units
        source = source_class.new(rows).tap { |s| allow(s).to receive(:workforce_units).and_raise(Timeout::Error) }

        expect { described_class.new(hierarchy, source: source).execute }.to raise_error(Timeout::Error)
        expect(units).to eq(stored_units)
      end
    end

    context 'with an empty report on the first sync' do
      it 'is rejected too' do
        expect(run([], []).reason).to eq(:report_empty)
      end
    end

    context 'when writing the people fails partway' do
      it 'records a failed run, raises the database error, and the next run converges', :aggregate_failures do
        stub_const('Workforce::Sync::PeopleWriter::BATCH_SIZE', 1)
        calls = 0
        allow(Workforce::Person).to receive(:upsert_changed).and_wrap_original do |original, *args|
          calls += 1
          raise ActiveRecord::StatementInvalid, 'DETAIL: Key (external_xid)=(100002)' if calls == 2

          original.call(*args)
        end

        expect { run }.to raise_error(ActiveRecord::StatementInvalid)
        expect(hierarchy.reload.last_sync_failure_reason).to eq('apply_failed')

        expect(run).to be_success
        expect(people.map { |_, xid, *| xid }).to eq(%w[100001 100002])
      end
    end

    context 'when another database statement fails' do
      using RSpec::Parameterized::TableSyntax

      where(:step, :receiver, :method_name) do
        'matching'           | Workforce::UserLookup  | :tenant_member_ids
        'writing defects'    | Workforce::SyncDefect  | :insert_for_hierarchy
      end

      with_them do
        it 'records and logs apply_failed, and raises the database error', :aggregate_failures do
          allow(receiver).to receive(method_name).and_raise(ActiveRecord::StatementInvalid)
          allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
          expect(Gitlab::AppJsonLogger).to receive(:info).with(hash_including(
            'message' => 'Workforce hierarchy sync finished', 'outcome' => 'failed', 'failure_reason' => 'apply_failed',
            'error_type' => 'ActiveRecord::StatementInvalid'
          ))

          expect { run }.to raise_error(ActiveRecord::StatementInvalid)
          expect(hierarchy.reload)
            .to have_attributes(last_sync_status: 'failed', last_sync_failure_reason: 'apply_failed')
        end
      end
    end

    context 'when recording the failure fails too' do
      it 'raises that error, with the first one as its cause' do
        allow(Workforce::UserLookup).to receive(:tenant_member_ids).and_raise(ActiveRecord::StatementInvalid)
        allow(hierarchy).to receive(:update!).and_raise(ActiveRecord::ConnectionNotEstablished)

        expect { run }.to raise_error(ActiveRecord::ConnectionNotEstablished) { |error|
          expect(error.cause).to be_a(ActiveRecord::StatementInvalid)
        }
      end
    end

    context 'with an organization tenant' do
      let_it_be(:organization_hierarchy) { create(:workforce_hierarchy, :instance_level) }

      it 'is not supported yet, and never calls the source' do
        source = source_class.new(rows, unit_rows)
        expect(source).not_to receive(:people)

        expect { described_class.new(organization_hierarchy, source: source).execute }
          .to raise_error(ArgumentError, /group tenants only/)
      end
    end
  end
end
