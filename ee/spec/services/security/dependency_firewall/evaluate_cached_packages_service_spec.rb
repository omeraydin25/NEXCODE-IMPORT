# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewall::EvaluateCachedPackagesService, feature_category: :dependency_firewall do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user) }

  let(:lodash) { { ecosystem: 'npm', name: 'lodash', version: '4.17.21' } }
  let(:left_pad) { { ecosystem: 'npm', name: 'left-pad', version: '1.3.0' } }
  let(:packages) { [lodash, left_pad] }
  let(:enforced) { true }

  subject(:result) { described_class.new(project: project, current_user: user, packages: packages).execute }

  def evaluation(outcome, reason: nil)
    ServiceResponse.success(payload: { outcome: outcome, reason: reason })
  end

  def stub_evaluation(package, response)
    allow(Security::DependencyFirewall::EvaluatePackageService).to receive(:new)
      .with(hash_including(package.merge(project: project, current_user: user, operation: 'download')))
      .and_return(instance_double(Security::DependencyFirewall::EvaluatePackageService, execute: response))
  end

  before do
    allow(Security::DependencyFirewall::Availability).to receive(:enforced_for?).with(project).and_return(enforced)
  end

  context 'when every package is allowed' do
    before do
      stub_evaluation(lodash, evaluation(:allowed))
      stub_evaluation(left_pad, evaluation(:allowed))
    end

    it 'returns an allowed verdict with no findings' do
      expect(result).to be_success
      expect(result.payload).to eq(outcome: :allowed, evaluated: 2, findings: [])
    end
  end

  context 'when packages have different outcomes' do
    before do
      stub_evaluation(lodash, evaluation(:warned, reason: 'warned by policy'))
      stub_evaluation(left_pad, evaluation(:blocked, reason: 'blocked by policy'))
    end

    it 'reports the most severe outcome and lists the findings' do
      expect(result.payload[:outcome]).to eq(:blocked)
      expect(result.payload[:findings]).to contain_exactly(
        lodash.merge(outcome: :warned, reason: 'warned by policy'),
        left_pad.merge(outcome: :blocked, reason: 'blocked by policy')
      )
    end
  end

  context 'when the same package is listed twice' do
    let(:packages) { [lodash, lodash] }

    it 'evaluates it once' do
      expect(Security::DependencyFirewall::EvaluatePackageService).to receive(:new).once
        .and_return(instance_double(Security::DependencyFirewall::EvaluatePackageService,
          execute: evaluation(:allowed)))

      expect(result.payload[:evaluated]).to eq(1)
    end
  end

  context 'when a package cannot be evaluated' do
    before do
      stub_evaluation(lodash, evaluation(:blocked))
      stub_evaluation(left_pad, ServiceResponse.error(message: 'failed', reason: :evaluation_failed))
    end

    it 'fails instead of returning a partial verdict' do
      expect(result).to be_error
      expect(result.reason).to eq(:evaluation_failed)
    end
  end

  context 'when the first package cannot be evaluated' do
    before do
      stub_evaluation(lodash, ServiceResponse.error(message: 'failed', reason: :evaluation_failed))
    end

    it 'stops without evaluating the remaining packages' do
      expect(Security::DependencyFirewall::EvaluatePackageService).not_to receive(:new)
        .with(hash_including(left_pad))

      expect(result.reason).to eq(:evaluation_failed)
    end
  end

  it 'logs the outcome, package count and duration' do
    stub_evaluation(lodash, evaluation(:allowed))
    stub_evaluation(left_pad, evaluation(:allowed))

    expect(Gitlab::AppJsonLogger).to receive(:info).with(
      hash_including('event' => 'dependency_firewall_cache_evaluation', 'outcome' => 'allowed', 'packages' => 2,
        'evaluation_duration_s' => kind_of(Float))
    )

    result
  end

  context 'when the firewall is not enforced for the project' do
    let(:enforced) { false }

    it 'returns not_enforced' do
      expect(result.reason).to eq(:not_enforced)
    end
  end

  describe 'package validation' do
    using RSpec::Parameterized::TableSyntax

    where(:case_name, :packages) do
      'no packages'          | []
      'a blank name'         | [{ ecosystem: 'npm', name: '', version: '1.0.0' }]
      'a blank version'      | [{ ecosystem: 'npm', name: 'lodash', version: '' }]
      'a name over 255 characters' | [{ ecosystem: 'npm', name: 'a' * 256, version: '1.0.0' }]
      'a version over 255 characters' | [{ ecosystem: 'npm', name: 'lodash', version: '1' * 256 }]
      'an unknown ecosystem' | [{ ecosystem: 'cobol', name: 'lodash', version: '1.0.0' }]
    end

    with_them do
      it 'returns invalid_packages' do
        expect(result.reason).to eq(:invalid_packages)
      end
    end

    context 'with more packages than the limit' do
      let(:packages) do
        Array.new(described_class::MAX_PACKAGES + 1) { |i| { ecosystem: 'npm', name: "pkg-#{i}", version: '1.0.0' } }
      end

      it 'returns invalid_packages' do
        expect(result.reason).to eq(:invalid_packages)
      end
    end
  end
end
