# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::ClustersController, :enable_admin_mode, feature_category: :deployment_management do
  include AccessMatchersForRequest

  let(:user) { create(:admin) }

  describe 'GET /admin/clusters/:id/environments' do
    let(:cluster) { create(:cluster, :instance, :provided_by_gcp) }

    before do
      create(:deployment, :success)
    end

    def get_cluster_environments
      sign_in(user)
      get environments_admin_cluster_path(cluster, format: :json)
    end

    describe 'functionality' do
      it 'responds successfully' do
        get_cluster_environments

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.headers['Poll-Interval']).to eq("5000")
      end
    end

    describe 'security' do
      it { expect { get_cluster_environments }.to be_allowed_for(:admin) }
      it { expect { get_cluster_environments }.to be_denied_for(:user) }
      it { expect { get_cluster_environments }.to be_denied_for(:external) }
    end
  end

  describe 'GET /admin/clusters/:id' do
    let(:cluster) { create(:cluster, :instance, :provided_by_gcp) }

    def get_cluster
      sign_in(user)
      get admin_cluster_path(cluster)
    end

    it 'expires etag cache to force reload environments list' do
      stub_licensed_features(cluster_deployments: true)
      expect_next_instance_of(Gitlab::EtagCaching::Store) do |store|
        expect(store).to receive(:touch)
          .with(environments_admin_cluster_path(cluster))
          .and_call_original
      end

      get_cluster
    end
  end
end
