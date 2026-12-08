# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SuggestionPolicy, feature_category: :code_review_workflow do
  include ProjectForksHelper

  let_it_be(:target_project) { create(:project, :private, :repository) }
  let_it_be(:fork_owner) { create(:user, developer_of: target_project) }
  let_it_be(:source_project) { fork_project(target_project, fork_owner, repository: true) }
  let_it_be(:merge_request) { create(:merge_request, source_project: source_project, target_project: target_project) }
  let_it_be(:note) do
    create(:diff_note_on_merge_request, noteable: merge_request, project: target_project)
  end

  let_it_be(:suggestion) { create(:suggestion, note: note) }

  subject(:policy) { described_class.new(user, suggestion) }

  describe 'apply_suggestion' do
    context 'when the user can push to the source branch and read the merge request' do
      let_it_be(:user) { create(:user, developer_of: source_project, reporter_of: target_project) }

      it { expect_allowed(:apply_suggestion) }
    end

    context 'when the user can push to the source branch but cannot read the merge request' do
      let_it_be(:user) { create(:user, developer_of: source_project) }

      it { expect_disallowed(:apply_suggestion) }
    end

    context 'when the user can read the merge request but cannot push to the source branch' do
      let_it_be(:user) { create(:user, reporter_of: [target_project, source_project]) }

      it { expect_disallowed(:apply_suggestion) }
    end
  end
end
