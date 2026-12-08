# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DapFactory::ValidateMergeRequestWorker, feature_category: :dap_triggers do
  # StageCheck excludes personal namespaces, so this needs a group-owned project.
  let_it_be(:project) { create(:project, :repository, :in_group) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project, target_project: project) }

  subject(:perform) { described_class.new.perform(merge_request.id) }

  before do
    stub_licensed_features(ai_catalog: true)
  end

  describe '#perform' do
    it 'validates the merge request' do
      expect(Ai::DapFactory::ValidateMergeRequestService).to receive(:new).with(merge_request: merge_request).once
        .and_return(instance_double(Ai::DapFactory::ValidateMergeRequestService, execute: ServiceResponse.success))

      perform
    end

    it 'does nothing when the Software Factory is off for the target project' do
      stub_feature_flags(dap_software_factory: false)

      expect(Ai::DapFactory::ValidateMergeRequestService).not_to receive(:new)

      perform
    end

    it 'does nothing when the merge request no longer exists' do
      expect(Ai::DapFactory::ValidateMergeRequestService).not_to receive(:new)

      described_class.new.perform(non_existing_record_id)
    end
  end

  it_behaves_like 'an idempotent worker' do
    let(:job_args) { [merge_request.id] }

    it 'posts no note, because the merge request does not change the factory file' do
      expect { perform_idempotent_work }.not_to change { merge_request.notes.count }
    end
  end
end
