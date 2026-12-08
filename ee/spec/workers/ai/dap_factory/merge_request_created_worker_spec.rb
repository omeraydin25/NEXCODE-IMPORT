# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DapFactory::MergeRequestCreatedWorker, feature_category: :dap_triggers do
  let_it_be(:project) { create(:project, :repository, :in_group) }
  let_it_be(:merge_request) do
    create(:merge_request, source_project: project, target_project: project,
      source_branch: 'feature', target_branch: 'master')
  end

  let(:event) do
    MergeRequests::AfterCreateCloudEvent.build(merge_request: merge_request, current_user: merge_request.author)
  end

  before do
    stub_licensed_features(ai_catalog: true)
  end

  it_behaves_like 'subscribes to event'

  it 'schedules a validation of the merge request' do
    expect(Ai::DapFactory::ValidateMergeRequestWorker).to receive(:perform_async).with(merge_request.id)

    consume_event(subscriber: described_class, event: event)
  end

  context 'when the Software Factory is off for the project' do
    before do
      stub_feature_flags(dap_software_factory: false)
    end

    it_behaves_like 'ignores the published event'
  end

  context 'when Duo features are disabled for the project' do
    before do
      ProjectSetting.upsert({ project_id: project.id, duo_features_enabled: false }, unique_by: :project_id)
    end

    it_behaves_like 'ignores the published event'
  end

  context 'when dap_software_factory is enabled for the project only' do
    before do
      stub_feature_flags(dap_software_factory: project)
    end

    it_behaves_like 'subscribes to event'
  end

  context 'when the merge request targets a branch other than the default branch' do
    let_it_be(:merge_request) do
      create(:merge_request, source_project: project, target_project: project,
        source_branch: 'improve/awesome', target_branch: 'markdown')
    end

    it_behaves_like 'ignores the published event'
  end

  describe '.dispatch?' do
    it 'is false when the project no longer exists' do
      allow(Project).to receive(:find_by_id).with(project.id).and_return(nil)

      expect(described_class.dispatch?(event)).to be(false)
    end

    it 'is false when the merge request no longer exists' do
      allow(MergeRequest).to receive(:find_by_id).with(merge_request.id).and_return(nil)

      expect(described_class.dispatch?(event)).to be(false)
    end
  end
end
