# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Metrics::GlobalSearchSlis, feature_category: :global_search do
  using RSpec::Parameterized::TableSyntax

  describe '#initialize_slis!' do
    let(:aggregations_label) { a_hash_including(endpoint_id: 'SearchController#aggregations') }

    where(:search_type, :search_scope, :search_level, :valid) do
      'advanced' | 'wiki_blobs' | 'global'  | true
      'advanced' | 'wiki_blobs' | 'project' | true
      'advanced' | 'blobs'      | 'global'  | true
      'zoekt'    | 'blobs'      | 'global'  | true
      'zoekt'    | 'blobs'      | 'group'   | true
      'zoekt'    | 'blobs'      | 'project' | true
      'advanced' | 'work_items' | 'global'  | true
      'basic'    | 'work_items' | 'global'  | true
      'basic'    | 'work_items' | 'group'   | true
      'zoekt'    | 'work_items' | 'global'  | false
      'zoekt'    | 'wiki_blobs' | 'global'  | false
    end

    with_them do
      it 'initializes valid label combinations and excludes impossible ones' do
        if valid
          expect(Gitlab::Metrics::Sli::Apdex).to receive(:initialize_sli).with(
            :global_search, array_including(a_hash_including(
              search_type: search_type, search_scope: search_scope, search_level: search_level
            ))
          )
        else
          expect(Gitlab::Metrics::Sli::Apdex).not_to receive(:initialize_sli).with(
            :global_search, array_including(a_hash_including(
              search_type: search_type, search_scope: search_scope, search_level: search_level
            ))
          )
        end

        described_class.initialize_slis!
      end
    end

    context 'when running in a web environment' do
      before do
        allow(Gitlab::Metrics::Environment).to receive_messages(web?: true, api?: false)
      end

      it 'includes SearchController#aggregations in Apdex SLI labels' do
        expect(Gitlab::Metrics::Sli::Apdex).to receive(:initialize_sli).with(
          :global_search, array_including(aggregations_label)
        )

        described_class.initialize_slis!
      end

      it 'includes SearchController#aggregations in ErrorRate SLI labels' do
        expect(Gitlab::Metrics::Sli::ErrorRate).to receive(:initialize_sli).with(
          :global_search, array_including(aggregations_label)
        )

        described_class.initialize_slis!
      end
    end

    context 'when running in an API environment' do
      before do
        allow(Gitlab::Metrics::Environment).to receive_messages(web?: false, api?: true)
      end

      it 'does not include SearchController#aggregations in SLI labels' do
        expect(Gitlab::Metrics::Sli::Apdex).not_to receive(:initialize_sli).with(
          :global_search, array_including(aggregations_label)
        )

        described_class.initialize_slis!
      end
    end
  end

  describe '#record_apdex with the duration histogram' do
    let(:duration_histogram) { instance_double(Prometheus::Client::Histogram, observe: nil) }

    before do
      allow(::Gitlab::ApplicationContext).to receive(:current_context_attribute).with(:caller_id).and_return('end')
      allow(Gitlab::AppJsonLogger).to receive(:info)

      described_class.clear_memoization(:duration_histogram)
      allow(Gitlab::Metrics).to receive(:histogram).and_call_original
      allow(Gitlab::Metrics).to receive(:histogram)
        .with(:gitlab_global_search_duration_seconds, anything, anything, anything)
        .and_return(duration_histogram)
    end

    after do
      described_class.clear_memoization(:duration_histogram)
    end

    where(:search_type, :search_scope) do
      'advanced' | 'users'
      'zoekt'    | 'blobs'
    end

    with_them do
      it 'keeps the EE-only search type on the histogram label' do
        described_class.record_apdex(
          elapsed: 3.25,
          search_type: search_type,
          search_level: 'group',
          search_scope: search_scope
        )

        expect(duration_histogram).to have_received(:observe).with(
          { search_type: search_type, search_level: 'group', search_scope: search_scope },
          3.25
        )
      end
    end
  end
end
