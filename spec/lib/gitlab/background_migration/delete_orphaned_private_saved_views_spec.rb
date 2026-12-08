# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::BackgroundMigration::DeleteOrphanedPrivateSavedViews, feature_category: :planning_views do
  let(:organizations) { table(:organizations) }
  let(:namespaces) { table(:namespaces) }
  let(:users) { table(:users) }
  let(:saved_views) { table(:saved_views) }
  let(:user_saved_views) { table(:user_saved_views) }

  let(:organization) { organizations.create!(name: 'organization', path: 'organization') }
  let(:group) { namespaces.create!(name: 'group', path: 'group', type: 'Group', organization_id: organization.id) }

  let(:author) { create_user('author@example.com', user_type: 0) }
  let(:subscriber) { create_user('subscriber@example.com', user_type: 0) }
  let(:ghost_user) { create_user('ghost@example.com', user_type: described_class::GHOST_USER_TYPE) }
  let(:other_ghost_user) { create_user('ghost2@example.com', user_type: described_class::GHOST_USER_TYPE) }

  let!(:private_ghost_view) { create_saved_view(private: true, created_by_id: ghost_user.id) }
  let!(:private_other_ghost_view) { create_saved_view(private: true, created_by_id: other_ghost_user.id) }
  let!(:private_authorless_view) { create_saved_view(private: true, created_by_id: nil) }
  let!(:private_author_view) { create_saved_view(private: true, created_by_id: author.id) }
  let!(:shared_ghost_view) { create_saved_view(private: false, created_by_id: ghost_user.id) }
  let!(:shared_authorless_view) { create_saved_view(private: false, created_by_id: nil) }
  let!(:shared_author_view) { create_saved_view(private: false, created_by_id: author.id) }

  let!(:orphaned_view_subscription) { subscribe(subscriber, private_ghost_view) }
  let!(:shared_view_subscription) { subscribe(subscriber, shared_ghost_view) }

  let(:start_cursor) { [saved_views.minimum(:id)] }
  let(:end_cursor) { [saved_views.maximum(:id)] }

  let(:migration) do
    described_class.new(
      start_cursor: start_cursor,
      end_cursor: end_cursor,
      batch_table: :saved_views,
      batch_column: :id,
      sub_batch_size: 2,
      pause_ms: 0,
      connection: ApplicationRecord.connection
    )
  end

  describe '#perform' do
    it 'deletes private views authored by a ghost user or by no one' do
      expect { migration.perform }.to change { saved_views.count }.from(7).to(4)

      expect(saved_views.pluck(:id)).to contain_exactly(
        private_author_view.id, shared_ghost_view.id, shared_authorless_view.id, shared_author_view.id
      )
    end

    it 'removes subscriptions to the deleted views only' do
      expect { migration.perform }.to change { user_saved_views.count }.from(2).to(1)

      expect(user_saved_views.pluck(:id)).to contain_exactly(shared_view_subscription.id)
    end

    context 'when the job range covers only some of the views' do
      let(:start_cursor) { [private_other_ghost_view.id] }
      let(:end_cursor) { [private_other_ghost_view.id] }

      it 'leaves orphaned views outside the range' do
        migration.perform

        expect(saved_views.where(private: true).pluck(:id)).to contain_exactly(
          private_ghost_view.id, private_authorless_view.id, private_author_view.id
        )
      end
    end

    context 'when there are no ghost users' do
      let(:ghost_user) { author }
      let(:other_ghost_user) { author }

      it 'deletes only private views with no author' do
        migration.perform

        expect(saved_views.where(private: true).pluck(:id)).to contain_exactly(
          private_ghost_view.id, private_other_ghost_view.id, private_author_view.id
        )
      end
    end
  end

  def create_user(email, user_type:)
    users.create!(email: email, projects_limit: 0, user_type: user_type, organization_id: organization.id)
  end

  def create_saved_view(private:, created_by_id:)
    saved_views.create!(
      namespace_id: group.id, name: 'view', version: 1, private: private, created_by_id: created_by_id
    )
  end

  def subscribe(user, saved_view)
    user_saved_views.create!(user_id: user.id, saved_view_id: saved_view.id, namespace_id: group.id)
  end
end
