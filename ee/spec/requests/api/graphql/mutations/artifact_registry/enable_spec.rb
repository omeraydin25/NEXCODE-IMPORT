# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Enabling an Artifact Registry', :use_clean_rails_memory_store_caching,
  feature_category: :artifact_registry do
  it_behaves_like 'an Artifact Registry condition mutation' do
    let(:mutation_name) { :artifact_registry_enable }
    let(:endpoint) { :enable_namespace }
    let(:target_status) { 'active' }
  end

  context 'when called by the artifactCentralEnable alias' do
    it_behaves_like 'an Artifact Registry condition mutation' do
      let(:mutation_name) { :artifact_central_enable }
      let(:endpoint) { :enable_namespace }
      let(:target_status) { 'active' }
    end
  end
end
