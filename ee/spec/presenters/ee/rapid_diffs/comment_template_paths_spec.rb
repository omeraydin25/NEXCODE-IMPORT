# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::RapidDiffs::CommentTemplatePaths, feature_category: :code_review_workflow do
  let_it_be(:group) { build_stubbed(:group) }
  let_it_be(:current_user) { build_stubbed(:user) }

  let(:project) { build_stubbed(:project, :repository, group: group) }
  let(:commit) { build_stubbed(:commit, project: project) }
  let(:merge_request) { build_stubbed(:merge_request, source_project: project) }
  let(:can_create_project_replies) { true }
  let(:can_create_group_replies) { true }

  where(:presenter_class, :resource) do
    [
      [::RapidDiffs::CommitPresenter, ref(:commit)],
      [::RapidDiffs::MergeRequestPresenter, ref(:merge_request)]
    ]
  end

  with_them do
    let(:presenter) do
      presenter_class.new(resource, diff_view: :inline, diff_options: {}, current_user: current_user)
    end

    subject(:paths) { presenter.new_comment_template_paths }

    before do
      allow(presenter).to receive(:can?).and_call_original
      allow(presenter).to receive(:can?)
        .with(current_user, :create_saved_reply, kind_of(Project)).and_return(can_create_project_replies)
      allow(presenter).to receive(:can?)
        .with(current_user, :create_saved_reply, kind_of(Group)).and_return(can_create_group_replies)
    end

    it 'includes user, project, and group comment template entries' do
      expect(paths).to contain_exactly(
        { text: 'Your comment templates', href: '/-/profile/comment_templates' },
        { text: 'Project comment templates', href: "/#{project.full_path}/-/comment_templates" },
        { text: 'Group comment templates', href: "/groups/#{group.full_path}/-/comment_templates" }
      )
    end

    context 'when user cannot create project saved replies' do
      let(:can_create_project_replies) { false }

      it 'omits the project entry' do
        expect(paths.pluck(:text)).not_to include('Project comment templates')
      end
    end

    context 'when user cannot create group saved replies' do
      let(:can_create_group_replies) { false }

      it 'omits the group entry' do
        expect(paths.pluck(:text)).not_to include('Group comment templates')
      end
    end

    context 'when project has no group' do
      let(:project) { build_stubbed(:project, :repository) }

      it 'omits the group entry' do
        expect(paths.pluck(:text)).not_to include('Group comment templates')
      end
    end
  end
end
