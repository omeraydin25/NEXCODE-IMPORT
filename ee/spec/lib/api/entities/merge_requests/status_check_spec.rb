# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Entities::MergeRequests::StatusCheck, feature_category: :source_code_management do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project) }

  let(:external_status_check) do
    build(:external_status_check, project: project, external_url: 'https://example.com/check?token=secret')
  end

  subject(:entity) do
    described_class.new(external_status_check, current_user: user, merge_request: merge_request, sha: 'abc').as_json
  end

  context 'when the user can read the status check URL' do
    before do
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?)
        .with(user, :read_merge_request_status_check_url, project).and_return(true)
    end

    it 'exposes the URL without the query string' do
      expect(entity[:external_url]).to eq('https://example.com/check')
    end
  end

  context 'when the user cannot read the status check URL' do
    before do
      allow(Ability).to receive(:allowed?).and_call_original
      allow(Ability).to receive(:allowed?)
        .with(user, :read_merge_request_status_check_url, project).and_return(false)
    end

    it 'returns an empty string' do
      expect(entity[:external_url]).to eq('')
    end
  end
end
