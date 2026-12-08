# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::DataSync::BaseCreateService, feature_category: :team_planning do
  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { create(:user) }
  let_it_be(:original_work_item) { create(:work_item, project: project) }

  describe '#initialize_callbacks!' do
    subject(:callbacks) do
      described_class.new(
        original_work_item: original_work_item,
        operation: :move,
        container: project.project_namespace,
        current_user: current_user,
        params: {}
      ).initialize_callbacks!(build(:work_item, project: project))
    end

    it 'gives every widget callback the same copied notes hash', :aggregate_failures do
      widget_classes = original_work_item.widgets.filter_map { |widget| widget.class.sync_data_callback_class }
      widget_callbacks = callbacks.select { |callback| widget_classes.include?(callback.class) }

      expect(widget_callbacks.map(&:class)).to include(WorkItems::DataSync::Widgets::Notes)
      expect(widget_callbacks.map(&:copied_notes)).to all(be(widget_callbacks.first.copied_notes))
    end
  end
end
