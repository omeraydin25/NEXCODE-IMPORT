# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::FoundationalFlow::Concurrency, feature_category: :duo_agent_platform do
  let(:revision_resolver) { ->(resource:) { "rev-#{resource.id}" } }

  subject(:concurrency) { described_class.new(config) }

  context 'when nothing is declared' do
    let(:config) { nil }

    it 'reads nothing', :aggregate_failures do
      expect(concurrency.declared?).to be(false)
      expect(concurrency.enabled_for?(build_stubbed(:project))).to be(false)
      expect(concurrency.live_statuses).to eq([])
      expect(concurrency.tracks_revision?).to be(false)
      expect(concurrency.supersede?).to be(false)
      expect(concurrency.revision_for(build_stubbed(:merge_request))).to be_nil
    end
  end

  context 'when options are declared' do
    let(:config) { { live_statuses: %w[created running], revision_resolver: revision_resolver, supersede: true } }

    it 'reads them', :aggregate_failures do
      merge_request = build_stubbed(:merge_request)

      expect(concurrency.declared?).to be(true)
      expect(concurrency.live_statuses).to match_array(%i[created running])
      expect(concurrency.tracks_revision?).to be(true)
      expect(concurrency.supersede?).to be(true)
      expect(concurrency.revision_for(merge_request)).to eq("rev-#{merge_request.id}")
    end
  end

  describe '#enabled_for?' do
    let(:container) { build_stubbed(:project) }

    context 'without a feature flag' do
      let(:config) { { live_statuses: %i[created] } }

      it { expect(concurrency.enabled_for?(container)).to be(true) }
    end

    context 'with a feature flag' do
      let_it_be(:group) { create(:group) }
      let_it_be(:project_in_group) { create(:project, group: group) }
      let_it_be(:other_project) { create(:project) }

      let(:config) { { live_statuses: %i[created], feature_flag: :flag_name } }

      before do
        stub_feature_flag_definition(:flag_name)
      end

      context 'when the flag is enabled for a project' do
        before do
          stub_feature_flags(flag_name: project_in_group)
        end

        it 'applies to that project only', :aggregate_failures do
          expect(concurrency.enabled_for?(project_in_group)).to be(true)
          expect(concurrency.enabled_for?(other_project)).to be(false)
        end
      end

      context 'when the flag is enabled for a group' do
        before do
          stub_feature_flags(flag_name: group)
        end

        it 'applies to projects in the group only', :aggregate_failures do
          expect(concurrency.enabled_for?(project_in_group)).to be(true)
          expect(concurrency.enabled_for?(other_project)).to be(false)
        end
      end

      context 'when the flag is disabled' do
        before do
          stub_feature_flags(flag_name: false)
        end

        it { expect(concurrency.enabled_for?(project_in_group)).to be(false) }
      end
    end
  end
end
