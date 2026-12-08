# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::SuggestedReviewers, feature_category: :code_review_workflow do
  using RSpec::Parameterized::TableSyntax

  describe '.available?' do
    let_it_be(:project) { create(:project) }

    subject(:available) { described_class.available?(project) }

    context 'on GitLab.com', :saas do
      context 'when the licensed feature is available' do
        before do
          stub_licensed_features(suggested_reviewers: true)
        end

        it { is_expected.to be false }

        context 'when the hide_suggested_reviewers feature flag is disabled' do
          before do
            stub_feature_flags(hide_suggested_reviewers: false)
          end

          it { is_expected.to be true }
        end
      end

      context 'when the licensed feature is unavailable' do
        before do
          stub_licensed_features(suggested_reviewers: false)
          stub_feature_flags(hide_suggested_reviewers: false)
        end

        it { is_expected.to be false }
      end
    end

    context 'on self-managed' do
      before do
        stub_licensed_features(suggested_reviewers: true)
        stub_feature_flags(hide_suggested_reviewers: false)
      end

      it { is_expected.to be false }
    end

    context 'with a request store', :request_store, :saas do
      before do
        stub_licensed_features(suggested_reviewers: true)
        stub_feature_flags(hide_suggested_reviewers: false)
      end

      it 'checks availability once per project' do
        expect(project).to receive(:licensed_feature_available?).with(:suggested_reviewers).once.and_call_original

        expect(Array.new(2) { described_class.available?(project) }).to all(be true)
      end
    end
  end

  describe '.enabled?' do
    let(:project) { build_stubbed(:project) }

    subject(:enabled) { described_class.enabled?(project) }

    where(:available, :setting_enabled, :expected) do
      true  | true  | true
      true  | false | false
      false | true  | false
    end

    with_them do
      before do
        allow(described_class).to receive(:available?).with(project).and_return(available)
        allow(project).to receive(:suggested_reviewers_enabled).and_return(setting_enabled)
      end

      it { is_expected.to be(expected) }
    end
  end
end
