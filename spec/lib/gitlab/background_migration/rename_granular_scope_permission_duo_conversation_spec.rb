# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundMigration::RenameGranularScopePermissionDuoConversation,
  feature_category: :permissions do
  let(:granular_scopes) { table(:granular_scopes) }
  let(:organization) { table(:organizations).create!(name: 'Organization', path: 'organization') }

  let!(:old_only_scope) { create_scope(%w[delete_conversation_thread]) }
  let!(:old_and_others_scope) { create_scope(%w[read_duo_conversation delete_conversation_thread read_user]) }
  let!(:old_and_new_scope) { create_scope(%w[delete_conversation_thread delete_duo_conversation]) }
  let!(:untouched_scope) { create_scope(%w[read_duo_conversation read_user]) }

  subject(:perform_migration) do
    described_class.new(
      start_cursor: [old_only_scope.id],
      end_cursor: [untouched_scope.id],
      batch_table: :granular_scopes,
      batch_column: :id,
      sub_batch_size: 2,
      pause_ms: 0,
      connection: ApplicationRecord.connection
    ).perform
  end

  it 'replaces delete_conversation_thread with delete_duo_conversation', :aggregate_failures do
    perform_migration

    expect(permissions_of(old_only_scope)).to eq(%w[delete_duo_conversation])
    expect(permissions_of(old_and_others_scope))
      .to match_array(%w[read_duo_conversation delete_duo_conversation read_user])
  end

  it 'keeps delete_duo_conversation once' do
    perform_migration

    expect(permissions_of(old_and_new_scope)).to eq(%w[delete_duo_conversation])
  end

  it 'leaves scopes without delete_conversation_thread untouched' do
    expect { perform_migration }.not_to change { permissions_of(untouched_scope) }
  end

  it 'resolves delete_duo_conversation to the raw permission delete_duo_conversation' do
    perform_migration

    expect(Authz::GranularScope.find(old_only_scope.id).expanded_permissions).to include(:delete_duo_conversation)
  end

  def create_scope(permissions)
    granular_scopes.create!(organization_id: organization.id, permissions: permissions, access: 0)
  end

  def permissions_of(scope)
    scope.reload.permissions
  end
end
