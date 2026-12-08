# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Encryption::DbKeyBaseRotation::RotationState, feature_category: :cell do
  subject(:state) { build_state('rotation') }

  def build_state(rotation_id)
    described_class.new(rotation_id)
  end

  describe '.new' do
    it 'raises with an unknown key family' do
      expect { described_class.new('rotation', key_family: :unknown) }
        .to raise_error(ArgumentError, 'Unknown key family: unknown')
    end
  end

  describe '#key_family' do
    it 'is db_key_base by default' do
      expect(state.key_family).to eq(:db_key_base)
    end
  end

  describe '#rotation_id' do
    it 'is the rotation id of the state' do
      expect(state.rotation_id).to eq('rotation')
    end
  end

  describe '#record_first_seen!' do
    it 'is the time of the first call', :aggregate_failures do
      first_seen_at = freeze_time { state.record_first_seen! }

      travel_to(1.hour.from_now) do
        expect(build_state('rotation').record_first_seen!).to eq(first_seen_at)
        expect(build_state('other rotation').record_first_seen!).to be_within(1.second).of(Time.current)
      end

      expect(first_seen_at).to be_within(1.second).of(Time.current)
    end

    it 'records the rotation in the db_key_base key family' do
      state.record_first_seen!

      expect(Cells::EncryptionKeyRotation.sole)
        .to have_attributes(key_family: 'db_key_base', rotation_id: 'rotation')
    end
  end

  describe '#first_seen_at' do
    it 'is nil before the rotation was first seen' do
      expect(state.first_seen_at).to be_nil
    end

    it 'is when the rotation was first seen' do
      first_seen_at = state.record_first_seen!

      expect(build_state('rotation').first_seen_at).to eq(first_seen_at)
    end
  end

  describe '#complete!' do
    it 'completes the rotation only', :aggregate_failures do
      expect { state.complete! }.to change { state.completed? }.from(false).to(true)
      expect(build_state('rotation')).to be_completed
      expect(build_state('other rotation')).not_to be_completed
    end

    it 'is true only for the call that completed the rotation', :aggregate_failures do
      expect(state.complete!).to be(true)
      expect(state.complete!).to be(false)
      expect(build_state('rotation').complete!).to be(false)
    end

    it 'keeps the time of the first completion' do
      freeze_time { build_state('rotation').complete! }
      first_completed_at = Cells::EncryptionKeyRotation.sole.completed_at

      travel_to(1.hour.from_now) { build_state('rotation').complete! }

      expect(Cells::EncryptionKeyRotation.sole.completed_at).to eq(first_completed_at)
    end

    it 'keeps the time the rotation was first seen' do
      first_seen_at = state.record_first_seen!
      travel_to(1.hour.from_now) { state.complete! }

      expect(build_state('rotation').first_seen_at).to eq(first_seen_at)
    end
  end

  describe 'reads' do
    it 'does not record the rotation', :aggregate_failures do
      expect(state.first_seen_at).to be_nil
      expect(state).not_to be_completed
      expect(state.table_status('web_hooks')).to be_nil
      expect(state.found_rows?('web_hooks', 1)).to be(false)

      expect(Cells::EncryptionKeyRotation.count).to eq(0)
    end

    it 'uses the primary', :aggregate_failures do
      session = ::Gitlab::Database::LoadBalancing::SessionMap.current(Cells::EncryptionKeyRotation.load_balancer)
      allow(::Gitlab::Database::LoadBalancing::SessionMap).to receive(:current).and_call_original
      allow(::Gitlab::Database::LoadBalancing::SessionMap)
        .to receive(:current).with(Cells::EncryptionKeyRotation.load_balancer).and_return(session)
      allow(session).to receive(:use_primary).and_call_original

      state.first_seen_at
      state.completed?
      state.table_status('web_hooks')
      state.found_rows?('web_hooks', 1)

      expect(session).to have_received(:use_primary).at_least(4).times
    end
  end

  describe '#table_status' do
    it 'looks the rotation up once it is found' do
      state.record_finished_pass!('web_hooks', 1)
      reader = build_state('rotation')
      allow(Cells::EncryptionKeyRotation).to receive(:find_rotation).and_call_original

      2.times { reader.table_status('web_hooks') }

      expect(Cells::EncryptionKeyRotation).to have_received(:find_rotation).once
    end

    it 'sees a rotation created after a miss' do
      reader = build_state('rotation')
      expect(reader.table_status('web_hooks')).to be_nil

      state.record_finished_pass!('web_hooks', 1)

      expect(reader.table_status('web_hooks')).to eq(1)
    end

    it 'is nil before a pass of the table finished' do
      expect(state.table_status('web_hooks')).to be_nil
    end

    it 'is the recorded status of the table', :aggregate_failures do
      state.record_finished_pass!('web_hooks', 2)
      state.finish_table!('integrations', :done)
      state.finish_table!('ci_variables', :exhausted)

      reloaded_state = build_state('rotation')
      expect(reloaded_state.table_status('web_hooks')).to eq(2)
      expect(reloaded_state.table_status('integrations')).to eq(:done)
      expect(reloaded_state.table_status('ci_variables')).to eq(:exhausted)
      expect(build_state('other rotation').table_status('web_hooks')).to be_nil
    end

    it 'is the final status once the table has one' do
      state.record_finished_pass!('web_hooks', 1)
      state.finish_table!('web_hooks', :done)
      state.record_finished_pass!('web_hooks', 2)

      expect(state.table_status('web_hooks')).to eq(:done)
    end
  end

  describe '#record_finished_pass!' do
    it 'records the last finished pass', :aggregate_failures do
      state.record_finished_pass!('web_hooks', 0)
      state.record_finished_pass!('web_hooks', 1)

      expect(state.table_status('web_hooks')).to eq(1)
    end

    it 'does not move the table back to an earlier pass' do
      state.record_finished_pass!('web_hooks', 2)
      build_state('rotation').record_finished_pass!('web_hooks', 1)

      expect(state.table_status('web_hooks')).to eq(2)
    end

    it 'raises when the pass number is not an Integer', :aggregate_failures do
      expect { state.record_finished_pass!('web_hooks', 'done') }
        .to raise_error(ArgumentError, 'Not a pass number: "done"')
      expect(Cells::EncryptionKeyRotationTable.count).to eq(0)
    end
  end

  describe '#finish_table!' do
    it 'raises with an unknown status', :aggregate_failures do
      expect { state.finish_table!('web_hooks', :unknown) }
        .to raise_error(ArgumentError, 'Unknown status: :unknown')
      expect(Cells::EncryptionKeyRotationTable.count).to eq(0)
    end
  end

  describe '#found_rows!' do
    it 'raises when the pass number is not an Integer', :aggregate_failures do
      expect { state.found_rows!('web_hooks', nil) }.to raise_error(ArgumentError, 'Not a pass number: nil')
      expect(Cells::EncryptionKeyRotationTable.count).to eq(0)
    end

    it 'records the pass of the table only', :aggregate_failures do
      expect { state.found_rows!('web_hooks', 1) }.to change { state.found_rows?('web_hooks', 1) }.to(true)
      expect(state.found_rows?('web_hooks', 2)).to be(false)
      expect(state.found_rows?('integrations', 1)).to be(false)
      expect(build_state('other rotation').found_rows?('web_hooks', 1)).to be(false)
    end

    it 'records each pass once' do
      2.times { state.found_rows!('web_hooks', 1) }
      state.found_rows!('web_hooks', 2)

      expect(Cells::EncryptionKeyRotationTable.sole.passes_with_rows).to match_array([1, 2])
    end

    it 'keeps the status of the table', :aggregate_failures do
      state.record_finished_pass!('web_hooks', 1)
      state.found_rows!('web_hooks', 2)

      expect(state.table_status('web_hooks')).to eq(1)
      expect(state.found_rows?('web_hooks', 2)).to be(true)
    end
  end
end
