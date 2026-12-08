# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundMigration::BackfillTermAgreementsFromAcceptedTermId, feature_category: :system_access do
  let(:organizations) { table(:organizations) }
  let(:users) { table(:users) }
  let(:terms) { table(:application_setting_terms) }
  let(:term_agreements) { table(:term_agreements) }

  let(:organization) { organizations.create!(name: 'org', path: 'org') }
  let(:old_term) { terms.create!(terms: 'old terms') }
  let(:term) { terms.create!(terms: 'terms') }

  let(:migration) do
    described_class.new(
      start_cursor: [users.minimum(:id)],
      end_cursor: [users.maximum(:id)],
      batch_table: :users,
      batch_column: :id,
      sub_batch_size: 2,
      pause_ms: 0,
      connection: ApplicationRecord.connection
    )
  end

  def create_user(name, accepted_term_id:)
    users.create!(email: "#{name}@example.com", username: name, projects_limit: 10,
      organization_id: organization.id, accepted_term_id: accepted_term_id)
  end

  def create_agreement(user, term, accepted:)
    term_agreements.create!(user_id: user.id, term_id: term.id, accepted: accepted)
  end

  def accepted_term_ids(user)
    term_agreements.where(user_id: user.id, accepted: true).pluck(:term_id)
  end

  it 'adds an accepted agreement for a user who has none' do
    user = create_user('none', accepted_term_id: term.id)

    migration.perform

    expect(accepted_term_ids(user)).to contain_exactly(term.id)
  end

  it 'sets term_uuid on the agreements it adds' do
    user = create_user('uuid', accepted_term_id: term.id)

    migration.perform

    expect(term_agreements.where(user_id: user.id).pluck(:term_uuid)).to contain_exactly(term.reload.uuid)
  end

  # RespondToTermsService saves the agreement and then the column with no transaction, so a concurrent
  # accept and decline, or a decline interrupted before it clears the column, can leave this state.
  it 'accepts a declined agreement for the term the user accepted' do
    user = create_user('declined', accepted_term_id: term.id)
    create_agreement(user, term, accepted: false)

    expect { migration.perform }.not_to change { term_agreements.count }

    expect(accepted_term_ids(user)).to contain_exactly(term.id)
  end

  it 'leaves a declined agreement alone when it changed after users was read' do
    user = create_user('responding', accepted_term_id: term.id)
    create_agreement(user, term, accepted: false).update_column(:updated_at, 1.minute.from_now)

    migration.perform

    expect(accepted_term_ids(user)).to be_empty
  end

  it 'adds an accepted agreement for the term when the user only accepted older terms' do
    user = create_user('older', accepted_term_id: term.id)
    create_agreement(user, old_term, accepted: true)

    migration.perform

    expect(accepted_term_ids(user)).to contain_exactly(old_term.id, term.id)
  end

  it 'leaves a user who already accepted the term alone' do
    user = create_user('accepted', accepted_term_id: term.id)
    create_agreement(user, term, accepted: true)

    expect { migration.perform }.not_to change { term_agreements.order(:id).pluck(:term_id, :accepted, :updated_at) }
  end

  it 'skips users without accepted_term_id' do
    create_user('never', accepted_term_id: nil)

    expect { migration.perform }.not_to change { term_agreements.count }
  end

  it 'skips an accepted_term_id that matches no terms' do
    create_user('dangling', accepted_term_id: non_existing_record_id)

    expect { migration.perform }.not_to change { term_agreements.count }
  end
end
