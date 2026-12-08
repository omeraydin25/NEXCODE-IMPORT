# frozen_string_literal: true

require 'spec_helper'

# Needs real concurrent connections, so it uses the :delete strategy and no let_it_be.
RSpec.describe AutoMerge::MergeTrainService, :delete, feature_category: :merge_trains do
  let!(:user) { create(:user) }
  let!(:project) do
    create(:project, :repository, merge_pipelines_enabled: true, merge_trains_enabled: true, maintainers: user)
  end

  let!(:merge_request) { create_on_train('feature') }
  let!(:merge_request_2) { create_on_train('signed-commits') }
  let!(:merge_request_3) { create_on_train('csv') }

  let(:service) { described_class.new(project, user) }
  let(:release) { Queue.new }
  let(:threads) { [] }

  before do
    allow(AutoMergeProcessWorker).to receive(:perform_async).and_return(nil)

    stub_licensed_features(merge_trains: true, merge_pipelines: true)
  end

  after do
    release << true
    threads.each { |thread| thread.join(10) }
  end

  def create_on_train(source_branch)
    create(:merge_request, :on_train,
      source_project: project, source_branch: source_branch,
      target_project: project, target_branch: 'master',
      status: MergeTrains::Car.state_machines[:status].states[:fresh].value)
  end

  def in_thread(&block)
    Thread.new(&block).tap { |thread| threads << thread }
  end

  def hold_uncommitted_deletion_of(car)
    deleted = Queue.new

    in_thread do
      ApplicationRecord.transaction do
        MergeTrains::Car.delete(car.id)
        deleted << ApplicationRecord.connection.select_value('SELECT pg_backend_pid()')
        release.pop(timeout: 10)
      end
    end

    deleted.pop(timeout: 10) || raise('the car was not deleted')
  end

  def wait_until_a_session_is_blocked_by(pid)
    Timeout.timeout(10) do
      sleep 0.01 until ApplicationRecord.connection.select_value(<<~SQL).present?
        SELECT 1 FROM pg_stat_activity WHERE pg_blocking_pids(pid) @> ARRAY[#{pid.to_i}] LIMIT 1
      SQL
    end
  end

  # The removal of merge_request overlaps an uncommitted removal of merge_request_2.
  shared_examples 'outdating the car behind a successor removed concurrently' do
    it 'outdates the car that is now behind the removed merge request' do
      deleter_pid = hold_uncommitted_deletion_of(merge_request_2.merge_train_car)

      removal = in_thread { remove }
      wait_until_a_session_is_blocked_by(deleter_pid)
      release << true

      expect(removal.value[:status]).to eq(:success)
      expect(merge_request_3.reset.merge_train_car).to be_stale
    end
  end

  describe '#cancel' do
    it_behaves_like 'outdating the car behind a successor removed concurrently' do
      let(:remove) { service.cancel(merge_request) }
    end
  end

  describe '#abort' do
    it_behaves_like 'outdating the car behind a successor removed concurrently' do
      let(:remove) { service.abort(merge_request, 'an error') }
    end
  end
end
