# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'shared/projects/_badges.html.haml', feature_category: :groups_and_projects do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:project) { build(:project) }

  describe 'badge rendering based on project status' do
    where(
      :deletion_in_progress, :scheduled_for_deletion, :show_archived_badge, :expected_badge_class, :expected_badge_text
    ) do
      true  | true  | true  | '.badge-warning' | 'Deletion in progress'
      true  | false | false | '.badge-warning' | 'Deletion in progress'
      false | true  | true  | '.badge-warning' | 'Pending deletion'
      false | true  | false | '.badge-warning' | 'Pending deletion'
      false | false | true  | '.badge-info'    | 'Archived'
      false | false | false | nil              | nil
    end

    with_them do
      before do
        allow(view).to receive(:show_archived_badge?).with(project).and_return(show_archived_badge)
        allow(project).to receive_messages(
          self_deletion_in_progress?: deletion_in_progress,
          scheduled_for_deletion_in_hierarchy_chain?: scheduled_for_deletion
        )
      end

      it 'renders the appropriate badge or no badge' do
        render 'shared/projects/badges', project: project

        if expected_badge_class
          expect(rendered).to have_css(expected_badge_class, text: expected_badge_text)
        else
          expect(rendered).to be_blank
        end
      end
    end
  end
end
