# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Query.ciMinutesUsage', :clean_gitlab_redis_rate_limiting, feature_category: :subscription_management do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:user_project) { create(:project, name: 'Project 1', namespace: user.namespace) }
  let_it_be_with_refind(:group) { create(:group, :public, name: 'test') }

  before_all do
    create(:ci_namespace_monthly_usage,
      namespace: user.namespace,
      amount_used: 50,
      shared_runners_duration: 100,
      date: Date.new(2021, 5, 1))

    create(:ci_project_monthly_usage,
      project: user_project,
      amount_used: 40,
      shared_runners_duration: 80,
      date: Date.new(2021, 5, 1))

    create(:ci_namespace_monthly_usage,
      namespace: user.namespace,
      amount_used: 60,
      shared_runners_duration: 70,
      date: Date.new(2021, 4, 1))

    create(:ci_project_monthly_usage,
      project: user_project,
      amount_used: 80,
      shared_runners_duration: 90,
      date: Date.new(2021, 4, 1))

    create(:ci_namespace_monthly_usage,
      namespace: group,
      amount_used: 100,
      shared_runners_duration: 200,
      date: Date.new(2021, 6, 1))

    create(:ci_namespace_monthly_usage,
      namespace: group,
      amount_used: 300,
      shared_runners_duration: 400,
      date: Date.new(2021, 7, 1))
  end

  subject(:result) { post_graphql(query, current_user: user) }

  context 'when no namespace_id is provided' do
    let(:query) do
      <<-QUERY
        {
          ciMinutesUsage {
            nodes {
              minutes
              sharedRunnersDuration
              month
              projects {
                nodes {
                  minutes
                  sharedRunnersDuration
                  project {
                    name
                  }
                }
              }
            }
          }
        }
      QUERY
    end

    context 'when date is not provided' do
      it 'returns the usage data for all months' do
        subject

        monthly_usage = graphql_data_at(:ci_minutes_usage, :nodes)

        expect(monthly_usage).to contain_exactly({
          'month' => 'April',
          'minutes' => 60,
          'sharedRunnersDuration' => 70,
          'projects' => {
            'nodes' => [{
              'minutes' => 80,
              'sharedRunnersDuration' => 90,
              'project' => {
                'name' => 'Project 1'
              }
            }]
          }
        },
          {
            'month' => 'May',
            'minutes' => 50,
            'sharedRunnersDuration' => 100,
            'projects' => {
              'nodes' => [{
                'minutes' => 40,
                'sharedRunnersDuration' => 80,
                'project' => {
                  'name' => 'Project 1'
                }
              }]
            }
          })
      end
    end

    context 'when date is provided' do
      let_it_be(:date) { Date.new(2021, 5, 1) }
      let(:query) do
        <<-QUERY
          {
            ciMinutesUsage(date: "#{date.iso8601}") {
              nodes {
                minutes
                sharedRunnersDuration
                month
                projects {
                  nodes {
                    minutes
                    sharedRunnersDuration
                    project {
                      name
                    }
                  }
                }
              }
            }
          }
        QUERY
      end

      context 'with usage data for the given month' do
        it 'returns the usage data for the given month only' do
          subject

          monthly_usage = graphql_data_at(:ci_minutes_usage, :nodes)

          expect(monthly_usage).to contain_exactly({
            'month' => 'May',
            'minutes' => 50,
            'sharedRunnersDuration' => 100,
            'projects' => {
              'nodes' => [{
                'minutes' => 40,
                'sharedRunnersDuration' => 80,
                'project' => {
                  'name' => user_project.name
                }
              }]
            }
          })
        end
      end
    end

    it 'does not create N+1 queries' do
      control_count = ActiveRecord::QueryRecorder.new do
        post_graphql(query, current_user: user)
      end
      expect(graphql_errors).to be_nil

      project_2 = create(:project, name: 'Project 2', namespace: user.namespace)
      create(:ci_project_monthly_usage, project: project_2, amount_used: 50, date: Date.new(2021, 5, 1))

      expect do
        post_graphql(query, current_user: user)
      end.not_to exceed_query_limit(control_count)
      expect(graphql_errors).to be_nil
    end
  end

  context 'when namespace_id is provided' do
    let(:namespace) { group }

    let(:query) do
      <<-QUERY
        {
          ciMinutesUsage(namespaceId: "#{namespace.to_global_id}") {
            nodes {
              minutes
              sharedRunnersDuration
              month
            }
          }
        }
      QUERY
    end

    context 'when group is root' do
      context 'when user is an owner' do
        before do
          group.add_owner(user)
        end

        context 'when date is not provided' do
          it 'returns the usage data for all months' do
            subject

            monthly_usage = graphql_data_at(:ci_minutes_usage, :nodes)

            expect(monthly_usage).to contain_exactly(
              {
                'month' => 'July',
                'minutes' => 300,
                'sharedRunnersDuration' => 400
              },
              {
                'month' => 'June',
                'minutes' => 100,
                'sharedRunnersDuration' => 200
              }
            )
          end
        end

        context 'when a month holds several shards' do
          before do
            create(:ci_namespace_monthly_usage,
              namespace: group,
              shard_number: 2,
              amount_used: 50,
              shared_runners_duration: 60,
              date: Date.new(2021, 7, 1))
          end

          it 'returns one node for each month with the shard values added together' do
            subject

            monthly_usage = graphql_data_at(:ci_minutes_usage, :nodes)

            expect(monthly_usage).to contain_exactly(
              {
                'month' => 'July',
                'minutes' => 350,
                'sharedRunnersDuration' => 460
              },
              {
                'month' => 'June',
                'minutes' => 100,
                'sharedRunnersDuration' => 200
              }
            )
          end
        end

        context 'when date is provided' do
          let_it_be(:date) { Date.new(2022, 10, 1) }
          let(:query) do
            <<-QUERY
              {
                ciMinutesUsage(namespaceId: "#{namespace.to_global_id}", date: "#{date.iso8601}") {
                  nodes {
                    minutes
                    sharedRunnersDuration
                    month
                  }
                }
              }
            QUERY
          end

          context 'with usage data for the given month' do
            before do
              create(:ci_namespace_monthly_usage,
                namespace: group,
                amount_used: 90,
                shared_runners_duration: 95,
                date: date)
            end

            it 'returns the usage data for the given month only' do
              subject

              monthly_usage = graphql_data_at(:ci_minutes_usage, :nodes)
              expect(monthly_usage).to contain_exactly({
                'month' => 'October',
                'minutes' => 90,
                'sharedRunnersDuration' => 95
              })
            end
          end
        end

        context 'when the query selects project details' do
          let_it_be(:july_date) { Date.new(2021, 7, 1) }
          let_it_be(:june_date) { Date.new(2021, 6, 1) }
          let_it_be(:subgroup) { create(:group, parent: group) }
          let_it_be(:control_projects) { [group, subgroup].map { |parent| create(:project, namespace: parent) } }

          let(:query) do
            <<~QUERY
              {
                ciMinutesUsage(namespaceId: "#{namespace.to_global_id}") {
                  nodes {
                    projects {
                      nodes {
                        minutes
                        project {
                          id
                          name
                          fullPath
                          nameWithNamespace
                          avatarUrl
                          webUrl
                        }
                      }
                    }
                  }
                }
              }
            QUERY
          end

          before_all do
            control_projects.product([july_date, june_date]).each do |project, month|
              create(:ci_project_monthly_usage, project: project, amount_used: 10, date: month)
            end
          end

          it 'loads the projects of all months without N+1 queries' do
            post_graphql(query, current_user: user)
            control = ActiveRecord::QueryRecorder.new { post_graphql(query, current_user: user) }
            expect(graphql_errors).to be_nil

            new_parents = [group, subgroup, create(:group, parent: group)]
            new_projects = new_parents.map { |parent| create(:project, namespace: parent) }
            new_projects.product([july_date, june_date]).each do |project, month|
              create(:ci_project_monthly_usage, project: project, amount_used: 10, date: month)
            end

            expect { post_graphql(query, current_user: user) }.not_to exceed_query_limit(control)
            expect(graphql_errors).to be_nil
            expect(graphql_data_at(:ci_minutes_usage, :nodes, :projects, :nodes, :project, :full_path))
              .to match_array([*control_projects, *new_projects].map(&:full_path) * 2)
          end
        end
      end

      context 'when user is not an owner' do
        before do
          group.add_developer(user)
        end

        it 'does not return usage data' do
          subject

          monthly_usage = graphql_data_at(:ci_minutes_usage, :nodes)
          expect(monthly_usage).to be_empty
        end
      end
    end

    context 'when group is a subgroup' do
      let(:subgroup) { create(:group, :public, parent: group) }
      let(:namespace) { subgroup }

      before do
        create(:ci_namespace_monthly_usage, namespace: subgroup)
        subgroup.add_owner(user)
      end

      it 'does not return usage data' do
        subject

        monthly_usage = graphql_data_at(:ci_minutes_usage, :nodes)
        expect(monthly_usage).to be_empty
      end
    end
  end

  describe 'projects rate limit' do
    let(:rate_limit_keys) { %i[ci_minutes_usage_projects_per_minute ci_minutes_usage_projects_per_hour] }
    let(:rate_limit_log_message) { 'Compute usage projects rate limit exceeded' }
    let(:nodes_query) { '{ ciMinutesUsage { nodes { minutes projects { nodes { minutes } } } } }' }
    let(:months_query) { '{ ciMinutesUsage { nodes { minutes } } }' }

    before do
      stub_saas_features(gitlab_com_subscriptions: true)
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
      allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original
    end

    def expect_rate_limit_checked
      rate_limit_keys.each do |key|
        expect(Gitlab::ApplicationRateLimiter).to have_received(:throttled?).with(key, scope: { user: user }).once
      end
    end

    def expect_rate_limit_not_checked
      rate_limit_keys.each do |key|
        expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled?).with(key, anything)
      end
    end

    it 'counts the request once when it selects projects for several months' do
      post_graphql(nodes_query, current_user: user)

      expect(graphql_errors).to be_nil
      expect(graphql_data_at(:ci_minutes_usage, :nodes).size).to eq(2)
      expect_rate_limit_checked
    end

    it 'does not count the request when it does not select projects' do
      post_graphql(months_query, current_user: user)

      expect(graphql_errors).to be_nil
      expect_rate_limit_not_checked
    end

    context 'when GitLab.com subscriptions are not available' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        stub_feature_flags(enforce_ci_minutes_usage_rate_limits: true)
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_return(true)
      end

      it 'does not count or log the request and returns the usage data' do
        post_graphql(nodes_query, current_user: user)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:ci_minutes_usage, :nodes)).to all(include('projects' => be_present))
        expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled?)
        expect(Gitlab::AppJsonLogger).not_to have_received(:info)
          .with(hash_including(Labkit::Fields::LOG_MESSAGE => rate_limit_log_message))
      end
    end

    context 'when the user is not signed in' do
      it 'does not count the request and returns no usage data' do
        post_graphql(nodes_query, current_user: nil)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:ci_minutes_usage, :nodes)).to be_empty
        expect_rate_limit_not_checked
      end
    end

    context 'when the user cannot read the usage of the namespace' do
      let_it_be(:developer_group) { create(:group, developers: user) }
      let_it_be(:developer_group_usage) { create(:ci_namespace_monthly_usage, namespace: developer_group) }
      let(:query) do
        "{ ciMinutesUsage(namespaceId: \"#{developer_group.to_global_id}\") " \
          '{ nodes { projects { nodes { minutes } } } } }'
      end

      it 'does not count the request and returns no usage data' do
        post_graphql(query, current_user: user)

        expect(graphql_errors).to be_nil
        expect(graphql_data_at(:ci_minutes_usage, :nodes)).to be_empty
        expect_rate_limit_not_checked
      end
    end

    context 'when the request passes the ID of a root group that the user owns' do
      let_it_be(:owned_group) { create(:group, owners: user) }
      let_it_be(:owned_group_usage) { create(:ci_namespace_monthly_usage, namespace: owned_group) }
      let(:query) do
        "{ ciMinutesUsage(namespaceId: \"#{owned_group.to_global_id}\") " \
          '{ nodes { projects { nodes { minutes } } } } }'
      end

      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(rate_limit_keys.first, scope: { user: user }).and_return(true)
        stub_feature_flags(enforce_ci_minutes_usage_rate_limits: owned_group)
      end

      it 'uses the group as the root namespace and as the flag actor' do
        post_graphql(query, current_user: user)

        expect_graphql_errors_to_include(Gitlab::ApplicationRateLimiter.throttled_error_message)
        expect(Gitlab::AppJsonLogger).to have_received(:info).with(
          hash_including(
            Labkit::Fields::LOG_MESSAGE => rate_limit_log_message,
            Labkit::Fields::GL_ROOT_NAMESPACE_ID => owned_group.id,
            Labkit::Fields::ADDITIONAL_DETAILS => a_string_ending_with('throttled: true')
          )
        )
      end
    end

    context 'when a window is exceeded' do
      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(rate_limit_keys.first, scope: { user: user }).and_return(true)
      end

      context 'when the enforce flag is disabled' do
        before do
          stub_feature_flags(enforce_ci_minutes_usage_rate_limits: false)
        end

        it 'logs the exceeded window and returns the usage data' do
          post_graphql(nodes_query, current_user: user)

          expect(graphql_errors).to be_nil
          expect(graphql_data_at(:ci_minutes_usage, :nodes)).to be_present
          expect(Gitlab::AppJsonLogger).to have_received(:info).with(
            hash_including(
              Labkit::Fields::LOG_MESSAGE => rate_limit_log_message,
              Labkit::Fields::CLASS_NAME => Types::Ci::Minutes::NamespaceMonthlyUsageType.name,
              Labkit::Fields::GL_USER_ID => user.id,
              Labkit::Fields::GL_ROOT_NAMESPACE_ID => user.namespace.id,
              Labkit::Fields::ADDITIONAL_DETAILS =>
                "exceeded_rate_limits: '#{rate_limit_keys.first}', throttled: false"
            )
          )
        end
      end

      context 'when the enforce flag is enabled' do
        before do
          stub_feature_flags(enforce_ci_minutes_usage_rate_limits: user.namespace)
        end

        it 'logs and returns the throttled error' do
          post_graphql(nodes_query, current_user: user)

          expect_graphql_errors_to_include(Gitlab::ApplicationRateLimiter.throttled_error_message)
          expect(graphql_data_at(:ci_minutes_usage, :nodes)).to all(include('minutes' => be_present, 'projects' => nil))
          expect(Gitlab::AppJsonLogger).to have_received(:info).with(
            hash_including(
              Labkit::Fields::LOG_MESSAGE => rate_limit_log_message,
              Labkit::Fields::ADDITIONAL_DETAILS => a_string_ending_with('throttled: true')
            )
          )
        end
      end
    end

    context 'when every window is exhausted' do
      before do
        rate_limit_keys.each do |key|
          limit = Gitlab::ApplicationRateLimiter::LabkitAdapter::SupportedRateLimits.limit_for(key)
          Gitlab::ApplicationRateLimiter.throttled?(key, scope: { user: user }, cost: limit)
        end

        stub_feature_flags(enforce_ci_minutes_usage_rate_limits: user.namespace)
      end

      it 'logs every exceeded window and returns the throttled error' do
        post_graphql(nodes_query, current_user: user)

        expect_graphql_errors_to_include(Gitlab::ApplicationRateLimiter.throttled_error_message)
        expect(Gitlab::AppJsonLogger).to have_received(:info).with(
          hash_including(
            Labkit::Fields::LOG_MESSAGE => rate_limit_log_message,
            Labkit::Fields::ADDITIONAL_DETAILS =>
              "exceeded_rate_limits: '#{rate_limit_keys.join(',')}', throttled: true"
          )
        )
      end
    end
  end
end
