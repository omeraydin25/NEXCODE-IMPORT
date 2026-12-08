# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::VisibilityLevelValidator, feature_category: :groups_and_projects do
  include ProjectForksHelper

  describe '#validate' do
    describe 'visibility level allowed by namespace' do
      context 'with a group' do
        let_it_be(:group) { create(:group, :internal) }

        it 'is invalid when the project is more visible than the group' do
          project = build(:project, :public, group: group)

          expect(project).to be_invalid
          expect(project.errors[:visibility_level]).to include('public is not allowed in a internal namespace.')
        end

        it 'is valid when the project is not more visible than the group' do
          project = build(:project, :internal, group: group)

          expect(project).to be_valid
        end
      end

      context 'with a personal namespace' do
        let_it_be(:namespace) { create(:namespace, visibility_level: Gitlab::VisibilityLevel::PRIVATE) }

        it 'is invalid when the project is more visible than the namespace' do
          project = build(:project, :internal, namespace: namespace)

          expect(project).to be_invalid
          expect(project.errors[:visibility_level]).to include('internal is not allowed in a private namespace.')
        end

        it 'is valid when the project is not more visible than the namespace' do
          project = build(:project, :private, namespace: namespace)

          expect(project).to be_valid
        end
      end
    end

    describe 'visibility level allowed as fork' do
      let_it_be(:source_project) { create(:project, :internal) }
      let(:forked_project) { fork_project(source_project) }

      it 'is invalid when the fork is more visible than the source project' do
        forked_project.visibility_level = Gitlab::VisibilityLevel::PUBLIC

        expect(forked_project).to be_invalid
        expect(forked_project.errors[:visibility_level]).to include(
          'public is not allowed since the fork source project has lower visibility.'
        )
      end

      it 'is valid when the fork is not more visible than the source project' do
        forked_project.visibility_level = Gitlab::VisibilityLevel::PRIVATE

        expect(forked_project).to be_valid
      end
    end

    describe 'when the validation runs' do
      let_it_be_with_reload(:project) { create(:project) }

      it 'validates new records' do
        new_project = build(:project)

        expect(new_project).to receive(:visibility_level_allowed_by_namespace?).and_call_original
        expect(new_project).to receive(:visibility_level_allowed_as_fork?).and_call_original

        new_project.valid?
      end

      it 'validates persisted records with visibility changes' do
        project.visibility_level = Gitlab::VisibilityLevel::INTERNAL

        expect(project).to receive(:visibility_level_allowed_by_namespace?).and_call_original
        expect(project).to receive(:visibility_level_allowed_as_fork?).and_call_original

        project.valid?
      end

      it 'does not validate persisted records without visibility changes' do
        project.updated_at = Time.current

        expect(project).not_to receive(:visibility_level_allowed_by_namespace?)
        expect(project).not_to receive(:visibility_level_allowed_as_fork?)

        project.valid?
      end
    end
  end
end
