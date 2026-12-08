# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ml::DestroyModelWorker, :aggregate_failures, feature_category: :mlops do
  let_it_be(:project) { create(:project) }

  let(:model) { create(:ml_models, :with_versions, project: project, deleted_on: 1.hour.ago) }
  let(:worker) { described_class.new }

  before do
    stub_const('Ml::DeleteMarkedModelService::BATCH_PAUSE', 0)
  end

  it_behaves_like 'worker with data consistency', described_class, data_consistency: :sticky

  it 'defers on the health of the tables it writes' do
    expect(described_class.database_health_check_attrs).to include(
      gitlab_schema: :gitlab_main_org,
      tables: %i[ml_candidates ml_model_version_metadata ml_model_versions packages_package_files packages_packages],
      delay_by: 1.minute
    )
  end

  describe '#perform_work' do
    subject(:perform_work) { worker.perform_work }

    it 'deletes the versions and the model and hands the experiment over' do
      experiment = model.default_experiment

      perform_work

      expect(Ml::Model.find_by(id: model.id)).to be_nil
      expect(experiment.reload).to have_attributes(model_id: nil, deleted_on: be_present)
      expect(worker.logging_extras).to include(
        'extra.ml_destroy_model_worker.model_id' => model.id,
        'extra.ml_destroy_model_worker.project_id' => project.id,
        'extra.ml_destroy_model_worker.written_rows' => 4,
        'extra.ml_destroy_model_worker.marked_rows' => 0,
        'extra.ml_destroy_model_worker.completed' => true
      )
    end

    it 'picks models with FOR UPDATE SKIP LOCKED' do
      model

      recorder = ActiveRecord::QueryRecorder.new { perform_work }

      expect(recorder.log.grep(/FROM "ml_models".*FOR UPDATE SKIP LOCKED/).size).to eq(1)
    end

    it 'skips a model that another job holds' do
      model
      held = create(:ml_models, project: project, deleted_on: 5.minutes.from_now)

      expect { perform_work }.not_to change { held.reload.deleted_on }
      expect(Ml::Model.find_by(id: model.id)).to be_nil
    end

    context 'when the slice reaches the row limit' do
      before do
        stub_const('Ml::DeleteMarkedModelService::BATCH_SIZE', 1)
        stub_const("#{described_class}::MAX_WRITTEN_ROWS", 2)
      end

      it 'puts the model back in the queue', :freeze_time do
        expect { perform_work }.to change { model.versions.count }.from(2).to(1)

        expect(model.reload.deleted_on).to eq(Time.current)
        expect(worker.logging_extras).to include('extra.ml_destroy_model_worker.completed' => false)
      end

      context 'when the last batch reaches the limit' do
        let(:model) do
          create(:ml_models, project: project, deleted_on: 1.hour.ago).tap do |model|
            create(:ml_model_versions, model: model)
          end
        end

        it 'deletes the model in the next job' do
          expect { perform_work }.to change { model.versions.count }.from(1).to(0)
          expect(model.reload).to be_present

          described_class.new.perform_work

          expect(Ml::Model.find_by(id: model.id)).to be_nil
        end
      end
    end

    context 'when deleting fails' do
      before do
        allow_next_found_instance_of(Ml::Model) do |instance|
          allow(instance).to receive(:destroy!).and_raise(ActiveRecord::StatementInvalid)
        end
      end

      it 'logs the error and keeps the model held until the claim expires', :freeze_time do
        expect(Gitlab::ErrorTracking).to receive(:log_exception)
          .with(an_instance_of(ActiveRecord::StatementInvalid),
            hash_including(model_id: model.id, Labkit::Fields::GL_PROJECT_ID => project.id, written_rows: 4,
              marked_rows: 0))

        perform_work

        expect(model.reload.deleted_on).to eq(described_class::CLAIM_TIMEOUT.from_now)
        expect(model.default_experiment.model_id).to eq(model.id)
      end
    end

    context 'when claiming a model fails' do
      it 'logs the error without model details' do
        allow(Ml::Model).to receive(:next_ready_for_deletion).and_raise(ActiveRecord::StatementInvalid)

        expect(Gitlab::ErrorTracking).to receive(:log_exception)
          .with(an_instance_of(ActiveRecord::StatementInvalid),
            hash_including(model_id: nil, Labkit::Fields::GL_PROJECT_ID => nil, written_rows: nil, marked_rows: nil))

        perform_work
      end
    end

    context 'when no model is marked for deletion' do
      let(:model) { create(:ml_models, :with_versions, project: project) }

      it 'does not delete anything' do
        model

        expect { perform_work }.not_to change { model.versions.count }
      end
    end

    it_behaves_like 'an idempotent worker' do
      it 'deletes the model' do
        model

        perform_idempotent_work

        expect(Ml::Model.find_by(id: model.id)).to be_nil
      end
    end
  end

  describe '#remaining_work_count' do
    before do
      create(:ml_models, project: project, deleted_on: 5.minutes.from_now)
      create(:ml_models, project: project)
    end

    it 'counts the models that are ready for deletion' do
      model

      expect(worker.remaining_work_count).to eq(1)
    end
  end
end
