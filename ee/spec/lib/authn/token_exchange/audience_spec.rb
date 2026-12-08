# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authn::TokenExchange::Audience, feature_category: :system_access do
  let_it_be(:user) { create(:user) }

  describe '.find' do
    it 'finds an audience by name' do
      expect(described_class.find('gitlab-artifact-registry').name).to eq('gitlab-artifact-registry')
    end

    it 'returns nil for an unknown name' do
      expect(described_class.find('gitlab-unknown')).to be_nil
    end
  end

  describe '.names' do
    it 'lists every audience once', :aggregate_failures do
      expect(described_class.names).to include('gitlab-artifact-registry')
      expect(described_class.names).to eq(described_class.names.uniq)
    end
  end

  # Token exchange tokens share the issuer, signing key and token_type with
  # StatelessAccessToken, so a distinct aud is what keeps them out of Rails auth.
  describe '.all' do
    it 'never targets the Rails audience StatelessAccessToken accepts' do
      expect(described_class.all.flat_map(&:audiences))
        .not_to include(::Authn::Tokens::StatelessAccessToken::RAILS_AUDIENCE)
    end
  end

  describe 'gitlab-artifact-registry' do
    subject(:audience) { described_class.find('gitlab-artifact-registry') }

    it 'lasts at most 12 hours' do
      expect(audience.max_ttl).to eq(12.hours.to_i)
    end

    it 'also grants the IAM data access audience' do
      expect(audience.audiences).to eq(%w[gitlab-artifact-registry gitlab-iam-data-access])
    end

    it 'is open to every user and to CI jobs', :aggregate_failures do
      expect(audience.enabled?(user)).to be(true)
      expect(audience.job_token_allowed?).to be(true)
    end
  end

  describe 'gitlab-autoflow' do
    subject(:audience) { described_class.find('gitlab-autoflow') }

    it 'grants no extra audience' do
      expect(audience.audiences).to eq(%w[gitlab-autoflow])
    end

    it 'is closed to CI jobs' do
      expect(audience.job_token_allowed?).to be(false)
    end

    it 'follows token_exchange_autoflow_audience', :aggregate_failures do
      stub_feature_flags(token_exchange_autoflow_audience: false)
      expect(audience.enabled?(user)).to be(false)

      stub_feature_flags(token_exchange_autoflow_audience: user)
      expect(audience.enabled?(user)).to be(true)
    end
  end

  describe 'Resource#enabled_for?' do
    it 'is true for any record when the resource has no enabled_for' do
      expect(described_class::Resource.new.enabled_for?(build_stubbed(:project))).to be(true)
    end
  end

  describe 'gitlab-repositories' do
    subject(:audience) { described_class.find('gitlab-repositories') }

    it 'lasts at most 15 minutes' do
      expect(audience.max_ttl).to eq(15.minutes.to_i)
    end

    it 'follows repositories_token_exchange', :aggregate_failures do
      stub_feature_flags(repositories_token_exchange: false)
      expect(audience.enabled?(user)).to be(false)

      stub_feature_flags(repositories_token_exchange: user)
      expect(audience.enabled?(user)).to be(true)
    end

    it 'is gated per project by repositories_token_exchange_project', :aggregate_failures do
      project = build_stubbed(:project)

      stub_feature_flags(repositories_token_exchange_project: false)
      expect(audience.resource.enabled_for?(project)).to be(false)

      stub_feature_flags(repositories_token_exchange_project: project)
      expect(audience.resource.enabled_for?(project)).to be(true)
      expect(audience.resource.enabled_for?(build_stubbed(:project))).to be(false)
    end

    it 'is bound to projects, with read and write actions', :aggregate_failures do
      expect(audience.resource.model).to eq(Project)
      expect(audience.resource.actions.keys).to eq(%w[read write])
      expect(audience.resource.default_actions).to eq(%w[read])
    end

    it 'names the repository in its authorization_details' do
      expect(audience.resource.authorization_details).to eq(Authn::TokenExchange::AuthorizationDetails::Repository)
    end
  end
end
