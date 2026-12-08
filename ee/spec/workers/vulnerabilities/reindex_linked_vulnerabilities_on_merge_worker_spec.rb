# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Vulnerabilities::ReindexLinkedVulnerabilitiesOnMergeWorker, :elastic,
  feature_category: :vulnerability_management do
  let_it_be(:merge_request) { create(:merge_request, :skip_diff_creation, :merged) }
  let_it_be(:vulnerability_read) { create(:vulnerability_read) }
  let_it_be(:unrelated_link) do
    create(:vulnerabilities_merge_request_link, vulnerability: create(:vulnerability_read).vulnerability,
      merge_request: create(:merge_request, :skip_diff_creation, :merged))
  end

  let(:source) { :ai_workflow }
  let!(:link) do
    create(:vulnerabilities_merge_request_link, vulnerability: vulnerability_read.vulnerability,
      merge_request: merge_request, source: source)
  end

  let(:data) { { merge_request_id: merge_request.id } }
  let(:event) { ::MergeRequests::MergedEvent.new(data: data) }
  let(:elasticsearch_enabled) { true }

  before do
    stub_ee_application_setting(elasticsearch_indexing: elasticsearch_enabled)
  end

  it_behaves_like 'subscribes to event'

  it 'has the correct concurrency limit' do
    expect(described_class.get_concurrency_limit).to eq(200)
  end

  describe '#handle_event' do
    using RSpec::Parameterized::TableSyntax

    where(source: %i[ai_workflow auto_remediation unknown])

    with_them do
      it 'tracks only the vulnerability reads linked to the merged merge request' do
        expect(::Elastic::ProcessBookkeepingService).to receive(:track!).once.with(vulnerability_read)

        consume_event(subscriber: described_class, event: event)
      end
    end

    it 'logs the number of linked vulnerabilities' do
      worker = described_class.new

      expect(worker).to receive(:log_extra_metadata_on_done).with(:linked_vulnerabilities_count, 1)

      worker.handle_event(event)
    end

    context 'when the merge request has more links than one batch' do
      let_it_be(:other_vulnerability_read) { create(:vulnerability_read) }

      before do
        stub_const("#{described_class}::BATCH_SIZE", 1)

        create(:vulnerabilities_merge_request_link, vulnerability: other_vulnerability_read.vulnerability,
          merge_request: merge_request)
      end

      it 'tracks the vulnerability reads of every batch' do
        expect(::Elastic::ProcessBookkeepingService).to receive(:track!).once.with(vulnerability_read)
        expect(::Elastic::ProcessBookkeepingService).to receive(:track!).once.with(other_vulnerability_read)

        consume_event(subscriber: described_class, event: event)
      end
    end

    context 'when the merge request has no vulnerability links' do
      let(:data) { { merge_request_id: non_existing_record_id } }

      it 'does not track anything' do
        expect(::Elastic::ProcessBookkeepingService).not_to receive(:track!)

        consume_event(subscriber: described_class, event: event)
      end
    end
  end

  describe '.dispatch?' do
    subject { described_class.dispatch?(event) }

    it { is_expected.to be(true) }

    context 'when the merge request has no vulnerability links' do
      let(:data) { { merge_request_id: non_existing_record_id } }

      it { is_expected.to be(false) }
    end
  end

  context 'when elasticsearch is not available' do
    let(:elasticsearch_enabled) { false }

    it_behaves_like 'ignores the published event'
  end

  context 'when the merge_request_statuses migration has not completed' do
    before do
      set_elasticsearch_migration_to(:add_merge_request_statuses_to_vulnerability, including: false)
    end

    it_behaves_like 'ignores the published event'
  end

  context 'when the merge request has no vulnerability links' do
    let(:data) { { merge_request_id: non_existing_record_id } }

    it_behaves_like 'ignores the published event'
  end
end
