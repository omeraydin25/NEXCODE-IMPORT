# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Initial indexing', :elastic, :sidekiq_inline, feature_category: :global_search do
  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: group) }
  let_it_be(:other_group) { create(:group) }

  before do
    stub_ee_application_setting(elasticsearch_indexing: true)

    ::Elastic::ProcessBookkeepingService.clear_tracking!
    ::Elastic::ProcessInitialBookkeepingService.clear_tracking!
  end

  it 'indexes every group' do
    Search::Elastic::TriggerIndexingWorker::TASKS.each do |task|
      Search::Elastic::TriggerIndexingWorker.new.perform(task)
    end

    ensure_elasticsearch_index!

    expect(items_in_index(Search::Elastic::References::Group.index))
      .to contain_exactly(group.id, subgroup.id, other_group.id)
  end
end
