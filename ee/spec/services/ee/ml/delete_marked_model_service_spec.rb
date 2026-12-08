# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ml::DeleteMarkedModelService, :aggregate_failures, feature_category: :mlops do
  let_it_be(:project) { create(:project) }

  let(:model) { create(:ml_models, project: project, deleted_on: Time.current) }
  let(:service) do
    described_class.new(model, max_rows: 1_000, max_marked_rows: 1_000,
      runtime_limiter: Gitlab::Metrics::RuntimeLimiter.new(1.minute))
  end

  before do
    stub_const("#{described_class}::BATCH_PAUSE", 0)
    stub_const("#{described_class}::BATCH_SIZE", 2)
  end

  describe '#execute' do
    context 'when the version packages are marked' do
      let!(:packages) do
        create_list(:ml_model_versions, 3, :with_package, model: model).map(&:package)
      end

      it 'creates the audit events without a user, one call for each batch of versions' do
        batches = []
        allow(Packages::CreateAuditEventsService).to receive(:new).and_wrap_original do |original, batch, **args|
          batches << batch.map(&:id)
          original.call(batch, **args)
        end

        service.execute

        expect(batches.map(&:size)).to eq([2, 1])
        expect(batches.flatten).to match_array(packages.map(&:id))
        expect(Packages::CreateAuditEventsService).to have_received(:new).twice.with(anything)
      end

      it 'skips a package that is already pending destruction' do
        packages.first.pending_destruction!
        batches = []
        allow(Packages::CreateAuditEventsService).to receive(:new).and_wrap_original do |original, batch, **args|
          batches << batch.map(&:id)
          original.call(batch, **args)
        end

        service.execute

        expect(batches.flatten).to match_array(packages.drop(1).map(&:id))
      end

      it 'sends the package_registry_package_deleted event when the namespace has audit events enabled' do
        create(:namespace_package_setting, namespace: project.namespace, audit_events_enabled: true)
        allow(Gitlab::Audit::Auditor).to receive(:audit).and_call_original

        service.execute

        expect(Gitlab::Audit::Auditor).to have_received(:audit)
          .with(hash_including(name: 'package_registry_package_deleted',
            author: be_a(Gitlab::Audit::UnauthenticatedAuthor).and(have_attributes(name: '(System)')))).twice
      end
    end

    context 'when a version has no package' do
      it 'creates no audit event' do
        create(:ml_model_versions, model: model, package: nil)

        expect(Packages::CreateAuditEventsService).not_to receive(:new)

        service.execute
      end
    end

    context 'when the namespace has audit events enabled' do
      before do
        stub_const("#{described_class}::BATCH_SIZE", 20)
        create(:namespace_package_setting, namespace: project.namespace, audit_events_enabled: true)
      end

      it 'adds no queries for each package of a batch' do
        # The package files are marked for each package by design, outside the audit path.
        file_queries = /packages_package_files/
        create(:ml_model_versions, :with_package, model: model)
        one_package = ActiveRecord::QueryRecorder.new { service.execute }

        model_with_three = create(:ml_models, project: project, deleted_on: Time.current)
        create_list(:ml_model_versions, 3, :with_package, model: model_with_three)
        service_with_three = described_class.new(model_with_three, max_rows: 1_000, max_marked_rows: 1_000,
          runtime_limiter: Gitlab::Metrics::RuntimeLimiter.new(1.minute))

        expect { service_with_three.execute }.not_to exceed_query_limit(one_package).ignoring(file_queries)
      end
    end
  end
end
