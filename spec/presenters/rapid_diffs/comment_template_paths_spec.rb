# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ::RapidDiffs::CommentTemplatePaths, feature_category: :code_review_workflow do
  let_it_be(:project) { build_stubbed(:project, :repository) }
  let_it_be(:current_user) { build_stubbed(:user) }

  where(:presenter_class, :resource) do
    [
      [::RapidDiffs::CommitPresenter, ref(:commit)],
      [::RapidDiffs::MergeRequestPresenter, ref(:merge_request)]
    ]
  end

  with_them do
    let(:commit) { build_stubbed(:commit, project: project) }
    let(:merge_request) { build_stubbed(:merge_request, source_project: project) }

    subject(:paths) do
      presenter_class.new(resource, diff_view: :inline, diff_options: {}, current_user: current_user)
        .new_comment_template_paths
    end

    it 'returns the user comment templates entry' do
      expect(paths).to contain_exactly({ text: 'Your comment templates', href: '/-/profile/comment_templates' })
    end
  end
end
