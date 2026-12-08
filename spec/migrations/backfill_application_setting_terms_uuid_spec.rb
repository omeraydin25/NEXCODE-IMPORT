# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe BackfillApplicationSettingTermsUuid, migration: :gitlab_main_cell_setting, feature_category: :system_access do
  let(:terms) { table(:application_setting_terms) }

  let!(:oldest) { terms.create!(terms: 'oldest', uuid: '01900000-0000-7000-8000-000000000003') }
  let!(:middle) { terms.create!(terms: 'middle', uuid: '01900000-0000-7000-8000-000000000002') }
  let!(:newest) { terms.create!(terms: 'newest', uuid: '01900000-0000-7000-8000-000000000001') }

  it 'gives every row a new UUIDv7' do
    expect { migrate! }.to change { terms.order(:id).pluck(:uuid) }

    expect(terms.pluck(:uuid)).to all(satisfy { |uuid| Gitlab::UUID.v7?(uuid) })
  end

  it 'orders UUIDs by id' do
    migrate!

    expect(terms.order(:uuid).pluck(:id)).to eq([oldest.id, middle.id, newest.id])
  end

  it 'sorts every new UUID below the UUIDs the rows had' do
    earliest_existing = terms.pluck(:uuid).min

    migrate!

    expect(terms.pluck(:uuid).max).to be < earliest_existing
  end

  context 'when there are no terms' do
    let!(:oldest) { nil }
    let!(:middle) { nil }
    let!(:newest) { nil }

    it 'does nothing' do
      expect { migrate! }.not_to raise_error
    end
  end
end
