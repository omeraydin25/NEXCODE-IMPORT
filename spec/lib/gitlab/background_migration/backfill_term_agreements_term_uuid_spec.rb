# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundMigration::BackfillTermAgreementsTermUuid, feature_category: :system_access do
  let(:organizations) { table(:organizations) }
  let(:users) { table(:users) }
  let(:terms) { table(:application_setting_terms) }
  let(:term_agreements) { table(:term_agreements) }

  let(:organization) { organizations.create!(name: 'org', path: 'org') }
  let(:user) do
    users.create!(email: 'user@example.com', projects_limit: 10, organization_id: organization.id)
  end

  let(:term) { terms.create!(terms: 'terms') }
  let(:other_term) { terms.create!(terms: 'other terms') }

  let!(:agreement) { create_agreement(term) }
  let!(:other_agreement) { create_agreement(other_term) }

  let(:migration) do
    described_class.new(
      start_cursor: [term_agreements.minimum(:id)],
      end_cursor: [term_agreements.maximum(:id)],
      batch_table: :term_agreements,
      batch_column: :id,
      sub_batch_size: 1,
      pause_ms: 0,
      connection: ApplicationRecord.connection
    )
  end

  def create_agreement(term)
    term_agreements.create!(term_id: term.id, user_id: user.id, accepted: true)
  end

  it "copies each agreement's term UUID" do
    migration.perform

    expect(agreement.reload.term_uuid).to eq(term.reload.uuid)
    expect(other_agreement.reload.term_uuid).to eq(other_term.reload.uuid)
  end

  it 'keeps a term UUID that is already set' do
    uuid = SecureRandom.uuid
    agreement.update!(term_uuid: uuid)

    expect { migration.perform }.not_to change { agreement.reload.term_uuid }.from(uuid)
  end
end
