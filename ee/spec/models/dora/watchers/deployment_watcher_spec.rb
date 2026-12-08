# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Dora::Watchers::DeploymentWatcher, feature_category: :devops_reports do
  describe '#process' do
    subject { described_class.new(deployment, event) }

    let(:deployment) { create(:deployment, :success, finished_at: finished_at) }
    let(:finished_at) { 1.day.ago }
    let(:event) { :successful }

    it 'enqueues metric refresh for finished_at date' do
      expect(::Dora::DailyMetrics::RefreshWorker)
        .to receive(:perform_async).with(deployment.environment_id, finished_at.to_date.to_s)

      subject.process
    end

    context 'when the project belongs to a non-default organization' do
      let_it_be(:project) { create(:project, :repository, organization: create(:organization)) }
      let(:deployment) do
        create(:deployment, :success, finished_at: finished_at, environment: create(:environment, project: project))
      end

      it 'enqueues metric refresh within the organization context of the project' do
        expect(::Dora::DailyMetrics::RefreshWorker).to receive(:perform_async) do
          expect(Gitlab::ApplicationContext.current).to include(
            'meta.project' => project.full_path,
            'meta.organization_id' => project.organization_id
          )
        end

        subject.process
      end
    end
  end
end
