# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::ClustersController, feature_category: :deployment_management do
  include AccessMatchersForRequest

  let_it_be(:group) { create(:group) }

  let(:user) { create(:user, maintainer_of: group) }

  describe 'GET /groups/:group_id/-/clusters/:id/environments' do
    let_it_be(:cluster) { create(:cluster_for_group, groups: [group]) }

    before_all do
      create(:deployment_cluster, cluster: cluster, deployment: create(:deployment, :success))
    end

    def get_cluster_environments
      sign_in(user)

      get environments_group_cluster_path(group, cluster, format: :json)
    end

    describe 'functionality' do
      it 'responds successfully' do
        get_cluster_environments

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.headers['Poll-Interval']).to eq("5000")
      end

      it 'avoids N+1 database queries' do
        stub_licensed_features(cluster_deployments: true)

        get_cluster_environments # warm up

        control = ActiveRecord::QueryRecorder.new(skip_cached: false) { get_cluster_environments }
        expect(json_response.size).to eq(1)
        deployment_count = 2

        create_list(:deployment, deployment_count, :success).each do |deployment|
          create(:deployment_cluster, cluster: cluster, deployment: deployment)
        end

        # TODO remove this leeway when we refactor away from deployment_platform
        # (https://gitlab.com/gitlab-org/gitlab/issues/13635)
        leeway = deployment_count * 3
        # The last deployment and its deployable are also loaded once per environment
        leeway += deployment_count * 2
        expect { get_cluster_environments }.not_to exceed_all_query_limit(control).with_threshold(leeway)
        expect(json_response.size).to eq(deployment_count + 1)
      end
    end

    describe 'security' do
      context 'when admin mode is enabled', :enable_admin_mode do
        it { expect { get_cluster_environments }.to be_allowed_for(:admin) }
      end

      context 'when admin mode is disabled' do
        it { expect { get_cluster_environments }.to be_denied_for(:admin) }
      end

      it { expect { get_cluster_environments }.to be_allowed_for(:owner).of(group) }
      it { expect { get_cluster_environments }.to be_allowed_for(:maintainer).of(group) }
      it { expect { get_cluster_environments }.to be_denied_for(:developer).of(group) }
      it { expect { get_cluster_environments }.to be_denied_for(:reporter).of(group) }
      it { expect { get_cluster_environments }.to be_denied_for(:guest).of(group) }
      it { expect { get_cluster_environments }.to be_denied_for(:user) }
      it { expect { get_cluster_environments }.to be_denied_for(:external) }
    end
  end

  describe 'GET /groups/:group_id/-/clusters/:id' do
    let(:cluster) { create(:cluster_for_group, groups: [group]) }

    it 'expires etag cache to force reload environments list' do
      sign_in(user)
      stub_licensed_features(cluster_deployments: true)
      expect_next_instance_of(Gitlab::EtagCaching::Store) do |store|
        expect(store).to receive(:touch)
          .with(environments_group_cluster_path(cluster.group, cluster))
          .and_call_original
      end

      get group_cluster_path(group, cluster)
    end
  end
end
