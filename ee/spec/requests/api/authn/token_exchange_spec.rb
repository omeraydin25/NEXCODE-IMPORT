# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Authn::TokenExchange, feature_category: :system_access do
  let_it_be(:user) { create(:user) }
  let_it_be(:pat) { create(:personal_access_token, user: user) }
  let_it_be(:second_user) { create(:user) }
  let_it_be(:second_pat) { create(:personal_access_token, user: second_user) }
  let_it_be(:cloud_connector_keys) { create(:cloud_connector_keys) }

  let(:url) { '/token_exchange' }
  let(:params) { { audience: 'gitlab-artifact-registry' } }

  describe 'POST /token_exchange', :clean_gitlab_redis_rate_limiting do
    # Verify with the loader's current key -- the exact key the issuer signed with.
    def token_claims
      public_key = ::CloudConnector::CachingKeyLoader.private_jwk.verify_key
      JWT.decode(json_response['access_token'], public_key, true, algorithm: 'RS256').first
    end

    context 'with a valid audience' do
      it 'returns a token for the authenticated user', :aggregate_failures do
        post(api(url, personal_access_token: pat), params: params)

        expect(response).to have_gitlab_http_status(:created)

        claims = token_claims
        expect(claims['aud']).to match_array(%w[gitlab-artifact-registry gitlab-iam-data-access])
        expect(claims['sub']).to eq(user.to_global_id.to_s)
        expect(claims['ver']).to eq(1)
        expect(claims['gitlab']).to include(
          'origin' => 'organization',
          'origin_id' => user.organization.uuid,
          'local_id' => user.id,
          'identity_kind' => 'user',
          'organization_role' => 'member'
        )

        %w[gitlab_realm gitlab_organization_id gitlab_organization_role].each do |removed|
          expect(claims).not_to have_key(removed)
        end
      end

      it 'issues a token with no scopes that Rails will not accept', :aggregate_failures do
        post(api(url, personal_access_token: pat), params: params.merge(scope: 'api ai_workflows', scopes: %w[api]))

        expect(response).to have_gitlab_http_status(:created)
        expect(token_claims['gitlab']).not_to have_key('scopes')

        prefixed = "#{::Authn::Tokens::StatelessAccessToken::TOKEN_PREFIX}#{json_response['access_token']}"
        expect(::Authn::Tokens::StatelessAccessToken.from_jwt(prefixed)).to be_nil
      end

      it 'responds with the RFC 8693 fields', :aggregate_failures do
        post(api(url, personal_access_token: pat), params: params.merge(expires_in: 600))

        expect(response).to have_gitlab_http_status(:created)
        expect(json_response).to include(
          'issued_token_type' => 'urn:ietf:params:oauth:token-type:jwt',
          'token_type' => 'Bearer',
          'expires_in' => 600
        )
        expect(json_response['token']).to eq(json_response['access_token'])
      end

      it 'tracks the issuance', :clean_gitlab_redis_shared_state do
        expect { post(api(url, personal_access_token: pat), params: params) }
          .to trigger_internal_events('issue_token_exchange_token')
          .with(category: 'InternalEventTracking', user: user, additional_properties: {
            label: 'gitlab-artifact-registry', property: 'pat'
          })
          .and increment_usage_metrics(
            'counts.count_total_issue_token_exchange_token',
            'counts.count_total_issue_token_exchange_token_weekly',
            'counts.count_total_issue_token_exchange_token_monthly',
            'counts.count_total_issue_token_exchange_token_for_artifact_registry',
            'counts.count_total_issue_token_exchange_token_for_artifact_registry_weekly',
            'counts.count_total_issue_token_exchange_token_for_artifact_registry_monthly',
            'redis_hll_counters.count_distinct_user_id_from_issue_token_exchange_token_weekly',
            'redis_hll_counters.count_distinct_user_id_from_issue_token_exchange_token_monthly'
          )
      end

      # Grape caps expires_in at the longest max_ttl, so only an audience with a
      # lower one reaches the clamp.
      context 'when the audience allows less than the requested lifetime' do
        before do
          allow(::Authn::TokenExchange::Audience.find('gitlab-artifact-registry'))
            .to receive(:max_ttl).and_return(10.minutes.to_i)
        end

        it 'grants the audience maximum', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: params.merge(expires_in: 1.hour.to_i))

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['exp'] - token_claims['iat']).to eq(10.minutes.to_i)
          expect(json_response['expires_in']).to eq(10.minutes.to_i)
        end
      end

      # Current.organization is resolved from this header with no membership
      # check, so the token must not follow it. Otherwise a caller could mint a
      # signed token naming an organization they have no relationship with.
      it 'ignores X-GitLab-Organization-ID and stays on the caller organization', :aggregate_failures do
        other_organization = create(:organization)

        post(api(url, personal_access_token: pat), params: params,
          headers: { 'X-GitLab-Organization-ID' => other_organization.id.to_s })

        expect(response).to have_gitlab_http_status(:created)
        expect(token_claims['gitlab']['origin_id']).to eq(user.organization.uuid)
        expect(token_claims['gitlab']['origin_id']).not_to eq(other_organization.uuid)
      end

      it 'returns not found when organization_id names an organization the caller does not belong to' do
        other = create(:organization)
        create(:artifact_registry_namespace_mapping, organization: other)

        post(api(url, personal_access_token: pat), params: params.merge(organization_id: other.id))

        expect(response).to have_gitlab_http_status(:not_found)
      end

      context 'when the caller belongs to one Artifact Registry organization' do
        let_it_be(:ar_organization) { create(:organization) }

        before_all do
          create(:artifact_registry_namespace_mapping, organization: ar_organization)
          create(:organization_user, organization: ar_organization, user: user)
        end

        it 'mints for that organization rather than the one owning the account', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: params)

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['gitlab']['origin_id']).to eq(ar_organization.uuid)
          expect(token_claims['gitlab']['origin_id']).not_to eq(user.organization.uuid)
        end

        context 'with a CI job token and no organization_id' do
          it 'mints when the job project is in that organization', :aggregate_failures do
            ci_build = create(:ci_build, :running, user: user, project: create(:project, organization: ar_organization))

            post(api(url), params: params.merge(job_token: ci_build.token))

            expect(response).to have_gitlab_http_status(:created)
            expect(token_claims['gitlab']['origin_id']).to eq(ar_organization.uuid)
          end

          it 'returns not found when the job project is in another organization' do
            ci_build = create(:ci_build, :running, user: user, project: create(:project))

            post(api(url), params: params.merge(job_token: ci_build.token))

            expect(response).to have_gitlab_http_status(:not_found)
          end
        end
      end

      context 'when the caller belongs to more than one Artifact Registry organization' do
        let(:organizations) { create_list(:organization, 2) }

        before do
          organizations.each do |organization|
            create(:artifact_registry_namespace_mapping, organization: organization)
            create(:organization_user, organization: organization, user: user)
          end
        end

        it 'refuses rather than minting a guess', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: params)

          expect(response).to have_gitlab_http_status(:conflict)
          expect(json_response['message']).to include('Pass organization_id to choose one')
        end

        it 'mints for the organization named by organization_id', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: params.merge(organization_id: organizations.last.id))

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['gitlab']['origin_id']).to eq(organizations.last.uuid)
        end

        it 'follows organization_id over a conflicting X-GitLab-Organization-ID header', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: params.merge(organization_id: organizations.last.id),
            headers: { 'X-GitLab-Organization-ID' => organizations.first.id.to_s })

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['gitlab']['origin_id']).to eq(organizations.last.uuid)
        end

        context 'with a CI job token' do
          let(:ci_build) do
            create(:ci_build, :running, user: user, project: create(:project, organization: organizations.first))
          end

          it 'mints for the job project organization when organization_id names it', :aggregate_failures do
            post(api(url), params: params.merge(job_token: ci_build.token, organization_id: organizations.first.id))

            expect(response).to have_gitlab_http_status(:created)
            expect(token_claims['gitlab']['origin_id']).to eq(organizations.first.uuid)
          end

          it 'returns not found when organization_id names another organization the user belongs to' do
            post(api(url), params: params.merge(job_token: ci_build.token, organization_id: organizations.last.id))

            expect(response).to have_gitlab_http_status(:not_found)
          end
        end

        it 'does not track an issuance' do
          expect { post(api(url, personal_access_token: pat), params: params) }
            .not_to trigger_internal_events('issue_token_exchange_token')
        end
      end

      context 'with a granular personal access token' do
        let_it_be(:granular_pat) { create(:granular_pat, user: user) }

        it 'issues a token (skip_granular_token_authorization is honoured)' do
          post(api(url, personal_access_token: granular_pat), params: params)

          expect(response).to have_gitlab_http_status(:created)
          expect(json_response['access_token']).to be_present
        end

        it 'tracks the issuance as a granular personal access token' do
          expect { post(api(url, personal_access_token: granular_pat), params: params) }
            .to trigger_internal_events('issue_token_exchange_token')
            .with(category: 'InternalEventTracking', user: user, additional_properties: {
              label: 'gitlab-artifact-registry', property: 'granular_pat'
            })
        end
      end

      context 'with an OAuth access token' do
        let_it_be(:oauth_token) { create(:oauth_access_token, resource_owner: user, scopes: [:api]) }

        it 'issues a token' do
          post(api(url, oauth_access_token: oauth_token), params: params)

          expect(response).to have_gitlab_http_status(:created)
          expect(json_response['access_token']).to be_present
        end

        it 'tracks the issuance as an OAuth token' do
          expect { post(api(url, oauth_access_token: oauth_token), params: params) }
            .to trigger_internal_events('issue_token_exchange_token')
            .with(category: 'InternalEventTracking', user: user, additional_properties: {
              label: 'gitlab-artifact-registry', property: 'oauth'
            })
        end
      end

      context 'with an IAM OAuth access token' do
        include_context 'with IAM authentication setup'

        let(:iam_token) do
          create_iam_access_token(user: user, scopes: %w[api], issuer: iam_issuer, private_key: private_key, kid: kid)
        end

        it 'tracks the issuance as an OAuth token' do
          expect { post(api(url), params: params, headers: { 'Authorization' => "Bearer #{iam_token}" }) }
            .to trigger_internal_events('issue_token_exchange_token')
            .with(category: 'InternalEventTracking', user: user, additional_properties: {
              label: 'gitlab-artifact-registry', property: 'oauth'
            })
        end
      end

      # No Duo Workflow caller grants the api scope today, so this token is
      # minted by hand to pin the value before such a caller exists.
      context 'with a stateless access token', :saas_duo_stateless_access_tokens do
        # CachingKeyLoader memoizes its key at the class level, so pin signing
        # and verification to this file's key.
        before do
          allow(::CloudConnector::CachingKeyLoader).to receive(:private_jwk).and_return(cloud_connector_keys.to_jwk)
          allow(::CloudConnector::Keys).to receive(:valid).and_return([cloud_connector_keys])
        end

        let(:stateless_token) do
          ::Authn::Tokens::StatelessAccessToken.issue(
            user: user, organization: user.organization, ttl: 5.minutes.to_i, scopes: %w[ai_workflows api]
          ).plaintext_token
        end

        it 'tracks the issuance as a stateless access token' do
          expect { post(api(url), params: params, headers: { 'Authorization' => "Bearer #{stateless_token}" }) }
            .to trigger_internal_events('issue_token_exchange_token')
            .with(category: 'InternalEventTracking', user: user, additional_properties: {
              label: 'gitlab-artifact-registry', property: 'stateless_access_token'
            })
        end
      end

      context 'with a service account personal access token' do
        let_it_be(:service_account) { create(:user, :service_account) }
        let_it_be(:service_account_pat) { create(:personal_access_token, user: service_account) }

        it 'tracks the issuance as a service account personal access token' do
          expect { post(api(url, personal_access_token: service_account_pat), params: params) }
            .to trigger_internal_events('issue_token_exchange_token')
            .with(category: 'InternalEventTracking', user: service_account, additional_properties: {
              label: 'gitlab-artifact-registry', property: 'service_account_pat'
            })
        end
      end

      context 'with a session' do
        before do
          sign_in(user)
        end

        it 'tracks the issuance as another credential' do
          expect { post(api(url), params: params) }
            .to trigger_internal_events('issue_token_exchange_token')
            .with(category: 'InternalEventTracking', user: user, additional_properties: {
              label: 'gitlab-artifact-registry', property: 'other'
            })
        end
      end

      context 'with a group access token' do
        let_it_be(:group) { create(:group) }
        let_it_be(:group_access_token) { create(:resource_access_token, resource: group) }

        it 'tracks the issuance as a resource access token' do
          expect { post(api(url, personal_access_token: group_access_token), params: params) }
            .to trigger_internal_events('issue_token_exchange_token')
            .with(
              category: 'InternalEventTracking',
              user: group_access_token.user,
              additional_properties: { label: 'gitlab-artifact-registry', property: 'resource_access_token' }
            )
        end
      end

      context 'with a project access token' do
        let_it_be(:project) { create(:project) }
        let_it_be(:project_access_token) { create(:resource_access_token, resource: project) }

        it 'issues a token' do
          post(api(url, personal_access_token: project_access_token), params: params)

          expect(response).to have_gitlab_http_status(:created)
          expect(json_response['access_token']).to be_present
          expect(token_claims['sub']).to eq(project_access_token.user.to_global_id.to_s)
        end

        it 'tracks the issuance as a resource access token' do
          expect { post(api(url, personal_access_token: project_access_token), params: params) }
            .to trigger_internal_events('issue_token_exchange_token')
            .with(
              category: 'InternalEventTracking',
              user: project_access_token.user,
              additional_properties: { label: 'gitlab-artifact-registry', property: 'resource_access_token' }
            )
        end
      end

      context 'with an admin' do
        let_it_be(:admin) { create(:admin) }

        it 'leaves gitlab.admin_mode out, even for a token with the admin_mode scope' do
          post(api(url, admin, admin_mode: true), params: params)

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['gitlab']).not_to have_key('admin_mode')
        end
      end

      context 'with a CI job token' do
        let_it_be(:project) { create(:project) }
        # The :running trait sets no timeout, so this build takes the
        # unknown-deadline path. Set started_at/timeout explicitly to exercise
        # the clamp.
        let_it_be(:ci_build) { create(:ci_build, :running, project: project, user: user) }

        it 'issues a token (job_token_allowed route_setting is honoured)' do
          post(api(url), params: params.merge(job_token: ci_build.token))

          expect(response).to have_gitlab_http_status(:created)
          expect(json_response['access_token']).to be_present
        end

        it 'ignores the scopes of a personal access token sent beside the job token' do
          read_pat = create(:personal_access_token, user: second_user, scopes: %w[read_repository])

          post(api(url), params: params,
            headers: { 'Authorization' => "Bearer #{ci_build.token}", 'PRIVATE-TOKEN' => read_pat.token })

          expect(response).to have_gitlab_http_status(:created)
        end

        it "issues the fallback token when the job user's organization has no Artifact Registry " \
          "and the job project is in another organization" do
          other_org_build = create(:ci_build, :running, user: user,
            project: create(:project, organization: create(:organization)))

          post(api(url), params: params.merge(job_token: other_org_build.token))

          expect(response).to have_gitlab_http_status(:created)
        end

        it 'tracks the issuance as a CI job token' do
          expect { post(api(url), params: params.merge(job_token: ci_build.token)) }
            .to trigger_internal_events('issue_token_exchange_token')
            .with(category: 'InternalEventTracking', user: user, additional_properties: {
              label: 'gitlab-artifact-registry', property: 'ci_job_token'
            })
        end

        # The credential a job mints must not outlive the job that asked for it.
        # These use `let`, not `let_it_be`: `let_it_be` runs before the
        # `freeze_time` hook, so the relative timestamps would drift.
        context 'when the job deadline is known', :freeze_time, :aggregate_failures do
          let(:job) do
            create(:ci_build, :running, project: project, user: user,
              started_at: 10.minutes.ago, timeout: 1.hour.to_i)
          end

          it 'clamps a request that exceeds the remaining job time' do
            post(api(url), params: params.merge(job_token: job.token, expires_in: 12.hours.to_i))

            expect(response).to have_gitlab_http_status(:created)
            expect(token_claims['exp'] - token_claims['iat']).to eq(50.minutes.to_i)
            expect(json_response['expires_in']).to eq(50.minutes.to_i)
          end

          it 'honours a request shorter than the remaining job time' do
            post(api(url), params: params.merge(job_token: job.token, expires_in: 60))

            expect(response).to have_gitlab_http_status(:created)
            expect(token_claims['exp'] - token_claims['iat']).to eq(60)
          end

          it 'is a no-op when the request equals the remaining job time' do
            post(api(url), params: params.merge(job_token: job.token, expires_in: 50.minutes.to_i))

            expect(response).to have_gitlab_http_status(:created)
            expect(token_claims['exp'] - token_claims['iat']).to eq(50.minutes.to_i)
          end
        end

        # The clamp has to bite below the default ttl, not only above it.
        context 'when less than the default ttl remains', :freeze_time, :aggregate_failures do
          let(:job) do
            create(:ci_build, :running, project: project, user: user,
              started_at: 59.minutes.ago, timeout: 1.hour.to_i)
          end

          it 'clamps an explicit request down to the remaining job time' do
            post(api(url), params: params.merge(job_token: job.token, expires_in: 12.hours.to_i))

            expect(response).to have_gitlab_http_status(:created)
            expect(token_claims['exp'] - token_claims['iat']).to eq(60)
          end

          it 'clamps the default ttl down to the remaining job time' do
            post(api(url), params: params.merge(job_token: job.token))

            expect(response).to have_gitlab_http_status(:created)
            expect(token_claims['exp'] - token_claims['iat']).to eq(60)
          end
        end

        context 'when the job deadline is unknown', :aggregate_failures do
          it 'falls back to the default ttl when the timeout is unset' do
            job = create(:ci_build, :running, project: project, user: user, timeout: nil)

            post(api(url), params: params.merge(job_token: job.token, expires_in: 12.hours.to_i))

            expect(response).to have_gitlab_http_status(:created)
            expect(token_claims['exp'] - token_claims['iat']).to eq(300)
          end

          it 'falls back to the default ttl when started_at is unset' do
            job = create(:ci_build, :running, project: project, user: user,
              started_at: nil, timeout: 1.hour.to_i)

            post(api(url), params: params.merge(job_token: job.token, expires_in: 12.hours.to_i))

            expect(response).to have_gitlab_http_status(:created)
            expect(token_claims['exp'] - token_claims['iat']).to eq(300)
          end
        end

        context 'when the job deadline has already passed', :freeze_time do
          it 'refuses the exchange' do
            job = create(:ci_build, :running, project: project, user: user,
              started_at: 3.hours.ago, timeout: 1.hour.to_i)

            post(api(url), params: params.merge(job_token: job.token, expires_in: 12.hours.to_i))

            expect(response).to have_gitlab_http_status(:forbidden)
          end

          it 'does not track an issuance' do
            job = create(:ci_build, :running, project: project, user: user,
              started_at: 3.hours.ago, timeout: 1.hour.to_i)

            expect { post(api(url), params: params.merge(job_token: job.token)) }
              .not_to trigger_internal_events('issue_token_exchange_token')
          end

          it 'refuses the exchange at exactly the deadline' do
            job = create(:ci_build, :running, project: project, user: user,
              started_at: 1.hour.ago, timeout: 1.hour.to_i)

            post(api(url), params: params.merge(job_token: job.token))

            expect(response).to have_gitlab_http_status(:forbidden)
          end
        end

        context 'when the job runs as a composite identity', :request_store do
          let_it_be(:ar_organization) { create(:organization) }
          let_it_be(:scoped_user) { create(:user) }
          let_it_be(:service_account) { create(:user, :ai_service_account) }
          let_it_be(:composite_project) do
            create(:project, :private, organization: ar_organization, developers: scoped_user)
          end

          let_it_be(:composite_build) do
            create(:ci_build, :running, project: composite_project, user: service_account,
              pipeline: create(:ci_pipeline, project: composite_project, user: service_account),
              options: { scoped_user_id: scoped_user.id })
          end

          before_all do
            create(:artifact_registry_namespace_mapping, organization: ar_organization)
          end

          it 'uses a job token that names the scoped user' do
            expect(::Ci::JobToken::Jwt.decode(composite_build.token)&.scoped_user).to eq(scoped_user)
          end

          it 'returns 403 and does not track an issuance', :aggregate_failures do
            expect { post(api(url), params: params.merge(job_token: composite_build.token)) }
              .not_to trigger_internal_events('issue_token_exchange_token')

            expect(response).to have_gitlab_http_status(:forbidden)
            expect(json_response['message']).to include('composite identity')
          end
        end
      end

      context 'with no expires_in' do
        it 'defaults to a 300 second ttl' do
          post(api(url, personal_access_token: pat), params: params)

          claims = token_claims
          expect(claims['exp'] - claims['iat']).to eq(300)
        end
      end

      context 'with expires_in within range' do
        it 'applies the requested expires_in' do
          post(api(url, personal_access_token: pat), params: params.merge(expires_in: 600))

          claims = token_claims
          expect(claims['exp'] - claims['iat']).to eq(600)
        end
      end

      context 'with expires_in at the upper bound' do
        it 'is not clamped for a caller that is not a job' do
          post(api(url, personal_access_token: pat), params: params.merge(expires_in: 12.hours.to_i))

          claims = token_claims
          expect(claims['exp'] - claims['iat']).to eq(12.hours.to_i)
        end
      end

      context 'with expires_in above the upper bound' do
        it 'returns 400' do
          post(api(url, personal_access_token: pat), params: params.merge(expires_in: 13.hours.to_i))

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end

      it 'carries no build metadata for a credential that is not a CI/CD ID token' do
        post(api(url, personal_access_token: pat), params: params)

        expect(token_claims['gitlab']).not_to have_key('job')
      end
    end

    context 'without an audience' do
      it 'returns 400', :aggregate_failures do
        post(api(url, personal_access_token: pat))

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to eq('audience is missing, audience does not have a valid value')
      end
    end

    context 'with a CI/CD ID token' do
      let_it_be(:project) { create(:project) }
      let_it_be(:pipeline) { create(:ci_pipeline, project: project) }
      # The ID token expires at the build timeout, kept below the 12h cap so
      # the ttl spec proves the ID token expiry is what clamps it.
      let_it_be(:ci_build) do
        create(:ci_build, :running, pipeline: pipeline, project: project, user: user, timeout: 1.hour.to_i)
      end

      let_it_be(:ci_jwt_signing_key) { OpenSSL::PKey::RSA.generate(2048) }

      let(:id_token_audience) { "#{Gitlab.config.gitlab.url}/api/v4/token_exchange" }
      let(:valid_id_token) { Gitlab::Ci::JwtV2.for_build(ci_build, aud: id_token_audience) }
      let(:id_token) { valid_id_token }
      let(:id_token_claims) { JWT.decode(id_token, nil, false).first }
      let(:headers) { { 'Authorization' => "Bearer #{id_token}" } }

      before do
        stub_application_setting(ci_jwt_signing_key: ci_jwt_signing_key.to_s)
      end

      def exchange(params: {})
        post(api(url), params: self.params.merge(params), headers: headers)
      end

      def resigned(changes)
        payload = JWT.decode(valid_id_token, nil, false).first.merge(changes)

        JWT.encode(payload, ci_jwt_signing_key, 'RS256', { kid: ci_jwt_signing_key.public_key.to_jwk[:kid] })
      end

      it 'mints a token for the job user carrying the build metadata', :aggregate_failures do
        exchange

        expect(response).to have_gitlab_http_status(:created)
        expect(token_claims['aud']).to match_array(%w[gitlab-artifact-registry gitlab-iam-data-access])
        expect(token_claims['sub']).to eq(user.to_global_id.to_s)
        expect(token_claims['gitlab']['job']).to eq(
          'project_id' => project.id,
          'git_commit_sha' => ci_build.sha,
          'pipeline_id' => pipeline.id,
          'job_id' => ci_build.id
        )
      end

      it 'tracks the issuance as a CI/CD ID token' do
        expect { exchange }
          .to trigger_internal_events('issue_token_exchange_token')
          .with(category: 'InternalEventTracking', user: user, additional_properties: {
            label: 'gitlab-artifact-registry', property: 'ci_id_token'
          })
      end

      it 'returns 400 without an audience, as for any other credential' do
        post(api(url), headers: headers)

        expect(response).to have_gitlab_http_status(:bad_request)
      end

      context 'when the ID token names the service in its target_audience claim' do
        let(:target_audience) { 'gitlab-artifact-registry' }
        let(:valid_id_token) do
          Gitlab::Ci::JwtV2.for_build(ci_build, aud: id_token_audience, target_audience: target_audience)
        end

        it 'mints for the claimed service without an audience parameter', :aggregate_failures do
          post(api(url), headers: headers)

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['aud']).to match_array(%w[gitlab-artifact-registry gitlab-iam-data-access])
        end

        it 'tracks the issuance with the claimed service' do
          expect { post(api(url), headers: headers) }
            .to trigger_internal_events('issue_token_exchange_token')
            .with(category: 'InternalEventTracking', user: user, additional_properties: {
              label: 'gitlab-artifact-registry', property: 'ci_id_token'
            })
        end

        it 'accepts an audience parameter that repeats the claim' do
          exchange

          expect(response).to have_gitlab_http_status(:created)
        end

        it 'refuses an audience parameter that names another service', :aggregate_failures do
          exchange(params: { audience: 'gitlab-autoflow' })

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['error'])
            .to eq('audience does not match the target_audience claim of the CI/CD ID token')
        end

        context 'when the claim names an unknown service' do
          let(:target_audience) { 'unknown' }

          it 'refuses the exchange like an unknown audience parameter', :aggregate_failures do
            post(api(url), headers: headers)

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['error']).to eq('audience does not have a valid value')
          end

          it 'does not fall back to an audience parameter that names a known service', :aggregate_failures do
            exchange

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['error'])
              .to eq('audience does not match the target_audience claim of the CI/CD ID token')
          end
        end

        context 'when the claim names a service closed to CI callers' do
          let(:target_audience) { 'gitlab-autoflow' }

          it 'refuses the exchange like an unknown audience', :aggregate_failures do
            post(api(url), headers: headers)

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['error']).to eq('audience does not have a valid value')
          end
        end

        context 'when the claim is not a string' do
          let(:id_token) { resigned('target_audience' => %w[gitlab-artifact-registry]) }

          it 'returns 401 rather than falling back to the audience parameter' do
            exchange

            expect(response).to have_gitlab_http_status(:unauthorized)
          end
        end
      end

      it 'caps the ttl at the ID token expiry', :freeze_time, :aggregate_failures do
        exchange(params: { expires_in: 12.hours.to_i })

        expect(response).to have_gitlab_http_status(:created)
        expect(token_claims['exp']).to eq(id_token_claims['exp'])
        expect(token_claims['exp'] - token_claims['iat']).to eq(1.hour.to_i)
      end

      context 'when the ID token expires before it reaches its maximum age' do
        let(:id_token) { resigned('exp' => 5.minutes.from_now.to_i) }

        # ruby-jwt still accepts the token within its last second, but less than a
        # whole second of ttl remains, so there is nothing left to grant.
        it 'refuses the exchange in the last second before the ID token expires', :aggregate_failures do
          headers
          last_second = Time.zone.at(id_token_claims['exp'] - 1) + 0.5.seconds

          travel_to(last_second, with_usec: true) { exchange }

          expect(response).to have_gitlab_http_status(:unauthorized)
          expect(json_response['message']).to include('CI/CD ID token that requested this token has expired')
        end
      end

      context 'when the ID token is exactly its maximum age old', :freeze_time do
        let(:max_age) { Authn::TokenExchange::CiIdToken::MAX_AGE.to_i }
        let(:id_token) { resigned('iat' => max_age.seconds.ago.to_i) }

        it 'mints a token and logs the age of the ID token', :aggregate_failures do
          allow(API::API::LOGGER).to receive(:info).and_call_original

          exchange

          expect(response).to have_gitlab_http_status(:created)
          expect(API::API::LOGGER).to have_received(:info)
            .with(hash_including('meta.ci_id_token_age_duration_s' => max_age))
        end
      end

      context 'when the ID token is older than its maximum age', :freeze_time do
        let(:max_age) { Authn::TokenExchange::CiIdToken::MAX_AGE.to_i }
        let(:id_token) { resigned('iat' => (max_age + 1).seconds.ago.to_i) }

        it 'returns 401 with the job and the age on the request log line', :aggregate_failures do
          expect(PersonalAccessToken).not_to receive(:find_by_token)
          expect(OauthAccessToken).not_to receive(:by_token)
          allow(API::API::LOGGER).to receive(:info).and_call_original

          exchange

          expect(response).to have_gitlab_http_status(:unauthorized)
          expect(API::API::LOGGER).to have_received(:info).with(hash_including(
            'meta.job_id' => ci_build.id,
            'meta.ci_id_token_jti' => id_token_claims['jti'],
            'meta.ci_id_token_age_duration_s' => max_age + 1
          ))
        end

        it 'does not track an issuance' do
          expect { exchange }.not_to trigger_internal_events('issue_token_exchange_token')
        end
      end

      it 'tags the request log line rather than writing a line of its own', :aggregate_failures do
        allow(API::API::LOGGER).to receive(:info).and_call_original
        expect(Gitlab::AuthLogger).not_to receive(:info)

        exchange

        expect(response).to have_gitlab_http_status(:created)
        expect(API::API::LOGGER).to have_received(:info).with(hash_including(
          token_type: 'CiIdToken',
          "meta.#{Labkit::Fields::GL_PROJECT_ID}" => project.id,
          'meta.job_id' => ci_build.id,
          'meta.pipeline_id' => pipeline.id,
          'meta.ci_id_token_jti' => id_token_claims['jti']
        ))
      end

      it 'tags the request log line of a refused request too', :aggregate_failures do
        allow(API::API::LOGGER).to receive(:info).and_call_original

        post(api(url), headers: headers)

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(API::API::LOGGER).to have_received(:info).with(hash_including(
          'meta.job_id' => ci_build.id,
          'meta.ci_id_token_jti' => id_token_claims['jti']
        ))
      end

      context 'when Rack::Attack also identifies the request' do
        include_context 'rack attack cache store'

        before do
          stub_application_setting(throttle_authenticated_api_enabled: true)
        end

        it 'verifies the ID token once per request' do
          expect(Authn::IamService::JwtValidationService).to receive(:new).once.and_call_original

          exchange
        end

        context 'when the ID token is not valid' do
          let(:id_token) { resigned('exp' => 1.minute.ago.to_i) }

          it 'logs the rejection once per request' do
            allow(Gitlab::AuthLogger).to receive(:error).and_call_original
            expect(Gitlab::AuthLogger).to receive(:error).with(hash_including(message: 'JWT validation failed')).once

            exchange
          end
        end
      end

      context 'when the ID token is not valid' do
        let(:id_token) do
          key = OpenSSL::PKey::RSA.generate(2048)
          payload = JWT.decode(Gitlab::Ci::JwtV2.for_build(ci_build, aud: id_token_audience), nil, false).first

          JWT.encode(payload, key, 'RS256', { kid: key.public_key.to_jwk[:kid] })
        end

        it 'returns 401 rather than trying other credential types', :aggregate_failures do
          expect(PersonalAccessToken).not_to receive(:find_by_token)
          expect(OauthAccessToken).not_to receive(:by_token)

          exchange

          expect(response).to have_gitlab_http_status(:unauthorized)
        end
      end

      context 'when the bearer value is a JWT whose payload is not an object' do
        let(:id_token) do
          header = Base64.urlsafe_encode64({ alg: 'none' }.to_json, padding: false)

          "#{header}.#{Base64.urlsafe_encode64('[]', padding: false)}."
        end

        it 'returns 401 rather than 500' do
          exchange

          expect(response).to have_gitlab_http_status(:unauthorized)
        end
      end

      context 'when the bearer value is a JWT whose header is not an object' do
        let(:id_token) { "#{Base64.urlsafe_encode64('[1]', padding: false)}.#{valid_id_token.split('.')[1]}.signature" }

        it 'returns 401 rather than 500' do
          exchange

          expect(response).to have_gitlab_http_status(:unauthorized)
        end
      end

      context 'when the ID token has expired' do
        let(:id_token) { resigned('exp' => 1.minute.ago.to_i) }

        it 'returns 401' do
          exchange

          expect(response).to have_gitlab_http_status(:unauthorized)
        end
      end

      context 'when the ID token names another relying party as well' do
        let(:id_token) { resigned('aud' => [id_token_audience, 'https://vault.example.com']) }

        it 'returns 401' do
          exchange

          expect(response).to have_gitlab_http_status(:unauthorized)
        end
      end

      context 'when the ID token was issued for another relying party' do
        let(:id_token_audience) { 'https://vault.example.com' }

        it 'returns 401' do
          exchange

          expect(response).to have_gitlab_http_status(:unauthorized)
        end
      end

      context 'when the job user is blocked' do
        let_it_be(:blocked_user) { create(:user, :blocked) }
        let_it_be(:ci_build) { create(:ci_build, :running, pipeline: pipeline, project: project, user: blocked_user) }

        it 'refuses the exchange' do
          exchange

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end

      context 'when the job user is banned' do
        let_it_be(:banned_user) { create(:user, :banned) }
        let_it_be(:ci_build) { create(:ci_build, :running, pipeline: pipeline, project: project, user: banned_user) }

        it 'refuses the exchange' do
          exchange

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end

      context 'when the job user is deactivated' do
        let_it_be(:deactivated_user) { create(:user, :deactivated) }
        let_it_be(:ci_build) do
          create(:ci_build, :running, pipeline: pipeline, project: project, user: deactivated_user)
        end

        it 'refuses the exchange' do
          exchange

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end

      context 'when the ID token names a user that no longer exists' do
        let(:id_token) { resigned('user_id' => non_existing_record_id.to_s) }

        it 'returns 401' do
          exchange

          expect(response).to have_gitlab_http_status(:unauthorized)
        end
      end

      # The ID token carries no scoped user, so exchanging it would act with
      # the service account's full permissions.
      context 'when the job user enforces composite identity' do
        let_it_be(:service_account) { create(:user, :ai_service_account) }
        let_it_be(:ci_build) do
          create(:ci_build, :running, pipeline: pipeline, project: project, user: service_account)
        end

        it 'returns 401 with the job on the request log line', :aggregate_failures do
          allow(API::API::LOGGER).to receive(:info).and_call_original

          exchange

          expect(response).to have_gitlab_http_status(:unauthorized)
          expect(API::API::LOGGER).to have_received(:info).with(hash_including('meta.job_id' => ci_build.id))
        end
      end

      context 'when the job user is an admin and admin mode is enabled' do
        let_it_be(:admin) { create(:admin) }
        let_it_be(:ci_build) { create(:ci_build, :running, pipeline: pipeline, project: project, user: admin) }

        before do
          stub_application_setting(admin_mode: true)
          # check_dpop! looks up every bearer as a PAT, whatever its type.
          stub_feature_flags(dpop_authentication: false)
        end

        it 'mints a token without entering admin mode or retrying the ID token as OAuth or PAT',
          :aggregate_failures do
          expect(PersonalAccessToken).not_to receive(:find_by_token)
          expect(OauthAccessToken).not_to receive(:by_token)
          expect(Gitlab::Auth::CurrentUserMode).not_to receive(:bypass_session!)

          exchange

          expect(response).to have_gitlab_http_status(:created)
        end

        # The exchange authenticates the ID token, so another admin's token must not bypass admin mode for it.
        it 'does not bypass admin mode for a personal access token sent as well' do
          other_admin_pat = create(:personal_access_token, user: create(:admin), scopes: [:api, :admin_mode])

          expect(Gitlab::Auth::CurrentUserMode).not_to receive(:bypass_session!)

          post(api(url), params: params, headers: headers.merge('PRIVATE-TOKEN' => other_admin_pat.token))

          expect(response).to have_gitlab_http_status(:created)
        end
      end

      it 'parses the CI JWT signing key once per request' do
        headers # signing the ID token parses the key too
        allow(OpenSSL::PKey::RSA).to receive(:new).and_call_original
        expect(OpenSSL::PKey::RSA).to receive(:new).with(ci_jwt_signing_key.to_s).once.and_call_original

        exchange
      end

      context 'when the job user belongs to one Artifact Registry organization' do
        let_it_be(:ar_organization) { create(:organization) }

        before_all do
          create(:artifact_registry_namespace_mapping, organization: ar_organization)
          create(:organization_user, organization: ar_organization, user: user)
        end

        it 'returns not found when the job project is in another organization' do
          exchange

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when the job user belongs to more than one Artifact Registry organization' do
        let_it_be(:organizations) { create_list(:organization, 2) }
        let_it_be(:job_project) { create(:project, organization: organizations.first) }
        let_it_be(:job_build) do
          create(:ci_build, :running, project: job_project, pipeline: create(:ci_pipeline, project: job_project),
            user: user, timeout: 1.hour.to_i)
        end

        let(:valid_id_token) { Gitlab::Ci::JwtV2.for_build(job_build, aud: id_token_audience) }

        before_all do
          organizations.each do |organization|
            create(:artifact_registry_namespace_mapping, organization: organization)
            create(:organization_user, organization: organization, user: user)
          end
        end

        it 'mints for the job project organization when organization_id names it', :aggregate_failures do
          exchange(params: { organization_id: organizations.first.id })

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['gitlab']['origin_id']).to eq(organizations.first.uuid)
        end

        it 'returns not found when organization_id names another organization the user belongs to' do
          exchange(params: { organization_id: organizations.last.id })

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when the ID token names a project that no longer exists' do
        let(:id_token) { resigned('job_project_id' => non_existing_record_id.to_s) }

        it 'returns not found', :aggregate_failures do
          exchange

          expect(response).to have_gitlab_http_status(:not_found)
          expect(json_response['message']).to eq('404 Project Not Found')
        end
      end

      it 'is not accepted by an endpoint that does not opt in' do
        get(api('/user'), headers: headers)

        expect(response).to have_gitlab_http_status(:unauthorized)
      end

      # The issues API checks quick actions through ScopeValidator, which builds a fresh authenticator.
      context 'with a personal access token as well, on an endpoint that does not opt in' do
        let_it_be(:issues_project) { create(:project, developers: user) }
        let_it_be(:api_pat) { create(:personal_access_token, user: user, scopes: [:api]) }

        it 'authenticates with the personal access token and applies quick actions', :aggregate_failures do
          post(api("/projects/#{issues_project.id}/issues"), params: { title: 'Issue', description: '/confidential' },
            headers: headers.merge('PRIVATE-TOKEN' => api_pat.token))

          expect(response).to have_gitlab_http_status(:created)
          expect(json_response['confidential']).to be(true)
        end
      end

      # The admin-mode check builds a fresh authenticator, which must read the PAT the endpoint read.
      context 'with a personal access token as well, on an endpoint that does not opt in, in admin mode' do
        let_it_be(:admin) { create(:admin, :with_namespace) }

        before do
          stub_application_setting(admin_mode: true)
          # check_dpop! looks up every bearer as a PAT, whatever its type.
          stub_feature_flags(dpop_authentication: false)
        end

        it 'bypasses admin mode for the owner of an admin_mode token, not the ID token user', :aggregate_failures do
          admin_pat = create(:personal_access_token, user: admin, scopes: [:api, :admin_mode])

          expect(Gitlab::Auth::CurrentUserMode).to receive(:bypass_session!).with(admin.id).and_call_original
          expect(Gitlab::Auth::CurrentUserMode).not_to receive(:bypass_session!).with(user.id)

          get(api('/user'), headers: headers.merge('PRIVATE-TOKEN' => admin_pat.token))

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['id']).to eq(admin.id)
        end

        it 'does not bypass admin mode for a token without the admin_mode scope', :aggregate_failures do
          api_only_pat = create(:personal_access_token, user: admin, scopes: [:api])

          expect(Gitlab::Auth::CurrentUserMode).not_to receive(:bypass_session!)

          get(api('/user'), headers: headers.merge('PRIVATE-TOKEN' => api_only_pat.token))

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['id']).to eq(admin.id)
        end
      end

      # The upload gate runs inside its own endpoint, which does not accept ID tokens.
      context 'on the Workhorse upload gate' do
        include WorkhorseHelpers

        let(:upload_path) { api('/internal/workhorse/authorize_upload') }

        it 'does not treat the ID token as authenticated' do
          post(upload_path, headers: headers.merge(workhorse_internal_api_request_header))

          expect(response).to have_gitlab_http_status(:unauthorized)
        end

        it 'authenticates a personal access token sent as well' do
          upload_pat = create(:personal_access_token, user: user, scopes: [:api])

          post(upload_path, headers: headers.merge(workhorse_internal_api_request_header)
            .merge('PRIVATE-TOKEN' => upload_pat.token))

          expect(response).to have_gitlab_http_status(:ok)
        end
      end
    end

    context 'with the gitlab-repositories audience' do
      # Not the organization that owns the caller's account, so the claims show which one a token speaks for.
      let_it_be(:project_organization) { create(:organization) }
      let_it_be(:project) { create(:project, :private, organization: project_organization, developers: user) }
      let_it_be(:repository_uuid) { SecureRandom.uuid }

      let(:repositories_params) { { audience: 'gitlab-repositories', resource: project.to_global_id.to_s } }

      before_all do
        create(:project_repository, project: project, repository_uuid: repository_uuid)
      end

      def authorization_details
        token_claims['authorization_details']
      end

      # The receiving service verifies these claims without calling back into
      # Rails, so pin the whole shape: any change here is a change to its contract.
      it 'returns a token for the project repository', :aggregate_failures do
        post(api(url, personal_access_token: pat), params: repositories_params)

        expect(response).to have_gitlab_http_status(:created)
        expect(json_response['scope']).to eq('read')

        claims = token_claims
        expect(claims['aud']).to eq(['gitlab-repositories'])
        expect(claims['sub']).to eq(user.to_global_id.to_s)
        expect(claims['gitlab']).to eq(
          'token_type' => 'stateless_access_token',
          'origin' => 'organization',
          'origin_id' => project_organization.uuid,
          'local_id' => user.id,
          'identity_kind' => 'user',
          'organization_role' => 'member'
        )
        expect(claims['authorization_details']).to eq([{
          'type' => 'gitlab_repository',
          'actions' => ['read'],
          'repository_uuid' => repository_uuid,
          'gl_project_path' => project.full_path
        }])
      end

      it "names the project's current path, after a rename", :aggregate_failures do
        # A fresh copy: the let_it_be project is frozen.
        renamed = Project.find(project.id)
        renamed.update!(path: "renamed-#{project.path}")
        expect(renamed.full_path).not_to eq(project.full_path)

        post(api(url, personal_access_token: pat), params: repositories_params)

        expect(response).to have_gitlab_http_status(:created)
        expect(authorization_details.first['gl_project_path']).to eq(renamed.full_path)
      end

      it 'tracks the issuance for the audience' do
        expect { post(api(url, personal_access_token: pat), params: repositories_params) }
          .to trigger_internal_events('issue_token_exchange_token')
          .with(category: 'InternalEventTracking', user: user, additional_properties: {
            label: 'gitlab-repositories', property: 'pat'
          })
      end

      it 'grants the requested actions', :aggregate_failures do
        post(api(url, personal_access_token: pat), params: repositories_params.merge(scope: 'read write'))

        expect(response).to have_gitlab_http_status(:created)
        expect(json_response['scope']).to eq('read write')
        expect(authorization_details.first['actions']).to eq(%w[read write])
      end

      it 'grants a repeated action once' do
        post(api(url, personal_access_token: pat), params: repositories_params.merge(scope: 'read read'))

        expect(authorization_details.first['actions']).to eq(%w[read])
      end

      context 'with a token limited to the repository scopes' do
        let(:read_pat) { create(:personal_access_token, user: user, scopes: %w[read_repository]) }
        let(:write_pat) { create(:personal_access_token, user: user, scopes: %w[write_repository]) }

        it 'lets read_repository mint a read token', :aggregate_failures do
          post(api(url, personal_access_token: read_pat), params: repositories_params)

          expect(response).to have_gitlab_http_status(:created)
          expect(authorization_details.first['actions']).to eq(%w[read])
        end

        it 'refuses write for a read_repository token', :aggregate_failures do
          post(api(url, personal_access_token: read_pat), params: repositories_params.merge(scope: 'write'))

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response['message']).to include('This credential cannot grant write access')
        end

        it 'lets write_repository mint both actions', :aggregate_failures do
          post(api(url, personal_access_token: write_pat), params: repositories_params.merge(scope: 'read write'))

          expect(response).to have_gitlab_http_status(:created)
          expect(authorization_details.first['actions']).to eq(%w[read write])
        end

        # Refused by the API's own scope check, before this endpoint: the repository scopes it
        # accepts must not let read_api in, which the API takes for GET and HEAD requests only.
        it 'refuses read_api as an insufficient scope', :aggregate_failures do
          post(api(url, personal_access_token: create(:personal_access_token, user: user, scopes: %w[read_api])),
            params: repositories_params)

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response['error']).to eq('insufficient_scope')
        end

        it 'does not mint for an audience that takes no resource', :aggregate_failures do
          post(api(url, personal_access_token: read_pat), params: params)

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response['message']).to include('This audience needs a token with the api scope')
        end
      end

      context 'when the repository has no repository_uuid yet' do
        let_it_be(:unassigned_project) { create(:project, :private, developers: user) }

        it 'refuses with invalid_target', :aggregate_failures do
          post(api(url, personal_access_token: pat),
            params: repositories_params.merge(resource: unassigned_project.to_global_id.to_s))

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['error']).to eq('invalid_target')
          expect(json_response['error_description']).to include('repository_uuid')
        end
      end

      it 'requires a resource', :aggregate_failures do
        post(api(url, personal_access_token: pat), params: { audience: 'gitlab-repositories' })

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to include('A resource is required')
      end

      it 'rejects a resource that is not a global ID' do
        post(api(url, personal_access_token: pat), params: repositories_params.merge(resource: project.id.to_s))

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to eq('invalid_target')
      end

      it 'rejects an unknown action', :aggregate_failures do
        post(api(url, personal_access_token: pat), params: repositories_params.merge(scope: 'read admin'))

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['message']).to include('Unknown scope: admin')
      end

      it 'does not find a resource of another type' do
        post(api(url, personal_access_token: pat), params: repositories_params.merge(resource: user.to_global_id.to_s))

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to eq('invalid_target')
      end

      it "does not mint for a snippet's repository", :aggregate_failures do
        snippet = create(:project_snippet, project: project, author: user)

        params = repositories_params.merge(resource: snippet.to_global_id.to_s)
        post(api(url, personal_access_token: pat), params: params)

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to eq('invalid_target')
      end

      it 'does not find a resource of an unknown type' do
        post(api(url, personal_access_token: pat), params: repositories_params.merge(resource: 'gid://gitlab/Nope/1'))

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to eq('invalid_target')
      end

      it 'answers the same for a project the caller cannot see as for one that does not exist', :aggregate_failures do
        post(api(url, personal_access_token: second_pat), params: repositories_params)
        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response['error']).to eq('invalid_target')
        hidden_response = json_response

        post(api(url, personal_access_token: pat),
          params: repositories_params.merge(resource: "gid://gitlab/Project/#{non_existing_record_id}"))

        expect(response).to have_gitlab_http_status(:bad_request)
        expect(json_response).to eq(hidden_response)
      end

      describe 'token lifetime', :freeze_time do
        def granted_ttl
          token_claims['exp'] - token_claims['iat']
        end

        it 'caps it at 15 minutes', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: repositories_params.merge(expires_in: 12.hours.to_i))

          expect(response).to have_gitlab_http_status(:created)
          expect(granted_ttl).to eq(15.minutes.to_i)
          expect(json_response['expires_in']).to eq(15.minutes.to_i)
        end

        it 'honours a shorter request' do
          post(api(url, personal_access_token: pat), params: repositories_params.merge(expires_in: 60))

          expect(granted_ttl).to eq(60)
        end
      end

      context 'when the caller can read but not push' do
        let_it_be(:reporter_project) { create(:project, :private, reporters: user) }

        before_all do
          create(:project_repository, project: reporter_project, repository_uuid: SecureRandom.uuid)
        end

        it 'grants read' do
          post(api(url, personal_access_token: pat),
            params: repositories_params.merge(resource: reporter_project.to_global_id.to_s))

          expect(authorization_details.first['actions']).to eq(%w[read])
        end

        it 'refuses write by the caller\'s ability, not the credential', :aggregate_failures do
          post(api(url, personal_access_token: pat),
            params: repositories_params.merge(resource: reporter_project.to_global_id.to_s, scope: 'write'))

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response['message']).to eq('403 Forbidden')
        end
      end

      context 'when the caller can see the project but not its code' do
        let_it_be(:guest_project) { create(:project, :private, guests: user) }

        before_all do
          create(:project_repository, project: guest_project, repository_uuid: SecureRandom.uuid)
        end

        it 'refuses read by the caller\'s ability, not the credential', :aggregate_failures do
          post(api(url, personal_access_token: pat),
            params: repositories_params.merge(resource: guest_project.to_global_id.to_s))

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response['message']).to eq('403 Forbidden')
        end
      end

      # Every user state that withholds access_git today also withholds the API, so stub the ability.
      context 'when the caller is denied Git access' do
        before do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(user, :access_git, :global).and_return(false)
        end

        it 'refuses the exchange, whether or not the project exists', :aggregate_failures do
          [project.to_global_id.to_s, "gid://gitlab/Project/#{non_existing_record_id}"].each do |resource|
            post(api(url, personal_access_token: pat), params: repositories_params.merge(resource: resource))

            expect(response).to have_gitlab_http_status(:forbidden)
            expect(json_response['message']).to eq('403 Forbidden')
          end
        end
      end

      context 'when the project is archived' do
        let_it_be(:archived_project) { create(:project, :private, :archived, developers: user) }

        it 'refuses write by the caller\'s ability, not the credential', :aggregate_failures do
          post(api(url, personal_access_token: pat),
            params: repositories_params.merge(resource: archived_project.to_global_id.to_s, scope: 'write'))

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response['message']).to eq('403 Forbidden')
        end
      end

      context 'when the project group requires fine-grained tokens' do
        let_it_be_with_refind(:group) { create(:group) }
        let_it_be(:group_project) { create(:project, :private, group: group, developers: user) }

        before do
          stub_feature_flags(granular_personal_access_tokens_enforcement_saas: group)
          group.namespace_settings.update!(enforce_granular_tokens: true, granular_tokens_enforced_after: Date.current)
        end

        it 'refuses a legacy personal access token, as Git over HTTP does', :aggregate_failures do
          post(api(url, personal_access_token: create(:personal_access_token, user: user)),
            params: repositories_params.merge(resource: group_project.to_global_id.to_s))

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response['message']).to include('This credential cannot grant read access')
        end
      end

      # Refused before the project is looked up, so a pipeline can't use its user's access to
      # tell a private project it can see from one it can't.
      shared_examples 'a credential that grants nothing' do
        let_it_be(:hidden_project) { create(:project, :private) }

        it 'refuses the exchange, since no action maps to it yet', :aggregate_failures do
          exchange(project.to_global_id.to_s)

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response['message']).to include('This credential cannot grant read access')
        end

        it 'answers the same for a hidden or missing project, without looking it up', :aggregate_failures do
          exchange(project.to_global_id.to_s)
          visible_response = json_response

          expect(GlobalID::Locator).not_to receive(:locate)

          [hidden_project.to_global_id.to_s, "gid://gitlab/Project/#{non_existing_record_id}"].each do |resource|
            exchange(resource)

            expect(response).to have_gitlab_http_status(:forbidden)
            expect(json_response).to eq(visible_response)
          end
        end
      end

      # The kinds that can grant are listed, so one added later grants nothing until it is.
      context 'with a kind of access token that is not listed as granting' do
        before do
          stub_const("#{described_class}::GRANTING_TOKEN_CLASSES", [::OauthAccessToken])
        end

        def exchange(resource)
          post(api(url, personal_access_token: pat), params: repositories_params.merge(resource: resource))
        end

        it_behaves_like 'a credential that grants nothing'
      end

      context 'with a granular personal access token' do
        let_it_be(:granular_pat) { create(:granular_pat, user: user) }

        def exchange(resource)
          post(api(url, personal_access_token: granular_pat), params: repositories_params.merge(resource: resource))
        end

        it_behaves_like 'a credential that grants nothing'

        it 'names every requested action in the refusal' do
          post(api(url, personal_access_token: granular_pat), params: repositories_params.merge(scope: 'read write'))

          expect(json_response['message']).to include('This credential cannot grant read or write access')
        end
      end

      context 'with a session' do
        before do
          sign_in(user)
        end

        def exchange(resource)
          post(api(url), params: repositories_params.merge(resource: resource))
        end

        it_behaves_like 'a credential that grants nothing'
      end

      context 'with a CI job token' do
        let_it_be(:ci_build) { create(:ci_build, :running, project: project, user: user) }

        def exchange(resource)
          post(api(url), params: repositories_params.merge(resource: resource, job_token: ci_build.token))
        end

        it_behaves_like 'a credential that grants nothing'

        # The access token is resolved beside the job token but never validated, so it must
        # not lend the job its scopes.
        context 'when the request also carries a personal access token with the api scope' do
          let(:job_bearer) { { 'Authorization' => "Bearer #{ci_build.token}" } }

          context 'with the PRIVATE-TOKEN header' do
            def exchange(resource)
              post(api(url), params: repositories_params.merge(resource: resource),
                headers: job_bearer.merge('PRIVATE-TOKEN' => second_pat.token))
            end

            it_behaves_like 'a credential that grants nothing'
          end

          context 'with the private_token parameter' do
            def exchange(resource)
              post(api(url), params: repositories_params.merge(resource: resource, private_token: second_pat.token),
                headers: job_bearer)
            end

            it_behaves_like 'a credential that grants nothing'
          end
        end
      end

      context 'with a CI/CD ID token' do
        let_it_be(:ci_build) { create(:ci_build, :running, project: project, user: user) }
        let_it_be(:ci_jwt_signing_key) { OpenSSL::PKey::RSA.generate(2048) }

        before do
          stub_application_setting(ci_jwt_signing_key: ci_jwt_signing_key.to_s)
        end

        def exchange(resource)
          id_token = Gitlab::Ci::JwtV2.for_build(ci_build, aud: "#{Gitlab.config.gitlab.url}/api/v4/token_exchange")

          post(api(url), params: repositories_params.merge(resource: resource),
            headers: { 'Authorization' => "Bearer #{id_token}" })
        end

        it_behaves_like 'a credential that grants nothing'
      end

      describe 'credential types', :saas_duo_stateless_access_tokens do
        using RSpec::Parameterized::TableSyntax

        include_context 'with IAM authentication setup'

        let_it_be(:other_project) { create(:project, :private) }
        let_it_be(:service_account) { create(:user, :service_account) }

        let(:oauth_api) { create(:oauth_access_token, resource_owner: user, scopes: [:api]) }
        let(:oauth_read) { create(:oauth_access_token, resource_owner: user, scopes: [:read_repository]) }
        let(:project_token) { create(:resource_access_token, resource: project) }
        let(:other_project_token) { create(:resource_access_token, resource: other_project) }
        let(:service_account_pat) { create(:personal_access_token, user: service_account) }
        let(:impersonation_token) { create(:personal_access_token, :impersonation, user: user) }
        let(:iam_token) do
          create_iam_access_token(user: user, scopes: %w[api], issuer: iam_issuer, private_key: private_key, kid: kid)
        end

        let(:stateless_token) do
          ::Authn::Tokens::StatelessAccessToken.issue(
            user: user, organization: user.organization, ttl: 5.minutes.to_i, scopes: %w[ai_workflows api]
          ).plaintext_token
        end

        before_all do
          project.add_developer(service_account)
        end

        before do
          # CachingKeyLoader memoizes its key at the class level, so pin the stateless token to this file's key.
          allow(::CloudConnector::CachingKeyLoader).to receive(:private_jwk).and_return(cloud_connector_keys.to_jwk)
          allow(::CloudConnector::Keys).to receive(:valid).and_return([cloud_connector_keys])
        end

        def exchange_with(credential, scope)
          request_params = repositories_params.merge(scope: scope)

          case credential
          when ::OauthAccessToken then post(api(url, oauth_access_token: credential), params: request_params)
          when ::PersonalAccessToken then post(api(url, personal_access_token: credential), params: request_params)
          else post(api(url), params: request_params, headers: { 'Authorization' => "Bearer #{credential}" })
          end
        end

        where(:credential, :scope, :status, :granted, :refusal) do
          ref(:oauth_api)           | 'read write' | :created     | 'read write' | nil
          ref(:oauth_read)          | 'read'       | :created     | 'read'       | nil
          ref(:oauth_read)          | 'read write' | :forbidden   | nil          | 'cannot grant write access'
          ref(:project_token)       | 'read write' | :created     | 'read write' | nil
          ref(:other_project_token) | 'read'       | :bad_request | nil          | 'invalid_target'
          ref(:service_account_pat) | 'read write' | :created     | 'read write' | nil
          ref(:impersonation_token) | 'read write' | :created     | 'read write' | nil
          ref(:iam_token)           | 'read write' | :created     | 'read write' | nil
          ref(:stateless_token)     | 'read write' | :forbidden   | nil          | 'cannot grant read or write access'
        end

        with_them do
          it 'grants what the credential and its user allow', :aggregate_failures do
            exchange_with(credential, scope)

            expect(response).to have_gitlab_http_status(status)
            expect(json_response['scope']).to eq(granted)
            expect(response.body).to include(refusal) if refusal
            expect(authorization_details.first['actions']).to eq(granted.split) if granted
          end
        end
      end

      context 'with a composite identity' do
        let_it_be(:service_account) { create(:user, :service_account, composite_identity_enforced: true) }
        let_it_be(:oauth_token) do
          create(:oauth_access_token, resource_owner: service_account, scopes: ['api', "user:#{user.id}"])
        end

        context 'when both the service account and the user can reach the project' do
          before_all do
            project.add_developer(service_account)
          end

          it 'refuses a repositories token', :aggregate_failures do
            post(api(url, oauth_access_token: oauth_token), params: repositories_params)

            expect(response).to have_gitlab_http_status(:forbidden)
            expect(json_response['message']).to include('composite identity')
          end
        end

        # The token would name the user alone, dropping the service account's side.
        it 'refuses an Artifact Registry token', :aggregate_failures do
          post(api(url, oauth_access_token: oauth_token), params: params)

          expect(response).to have_gitlab_http_status(:forbidden)
          expect(json_response['message']).to include('composite identity')
        end
      end

      context 'when the repositories_token_exchange feature flag is disabled' do
        before do
          stub_feature_flags(repositories_token_exchange: false)
        end

        it 'answers as for an unknown audience', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: { audience: 'unknown' })
          unknown_audience_response = json_response

          post(api(url, personal_access_token: pat), params: repositories_params)

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response).to eq(unknown_audience_response)
        end
      end

      context 'when the repositories_token_exchange feature flag is enabled for another user only' do
        before do
          stub_feature_flags(repositories_token_exchange: second_user)
        end

        it 'answers as for an unknown audience', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: { audience: 'unknown' })
          unknown_audience_response = json_response

          post(api(url, personal_access_token: pat), params: repositories_params)

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response).to eq(unknown_audience_response)
        end
      end

      context 'when the repositories_token_exchange_project feature flag is disabled' do
        before do
          stub_feature_flags(repositories_token_exchange_project: false)
        end

        it 'refuses with invalid_target', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: repositories_params)

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['error']).to eq('invalid_target')
          expect(json_response['error_description']).to eq('The audience is not enabled for this resource.')
        end

        it 'answers a caller who cannot see the project as when the flag is enabled', :aggregate_failures do
          post(api(url, personal_access_token: second_pat), params: repositories_params)
          flag_disabled_response = json_response

          stub_feature_flags(repositories_token_exchange_project: true)
          post(api(url, personal_access_token: second_pat), params: repositories_params)

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(flag_disabled_response).to eq(json_response)
        end

        it 'refuses a caller without access to the repository as when the flag is enabled', :aggregate_failures do
          guest = create(:user)
          project.add_guest(guest)
          guest_pat = create(:personal_access_token, user: guest)

          post(api(url, personal_access_token: guest_pat), params: repositories_params)

          expect(response).to have_gitlab_http_status(:forbidden)
        end
      end

      context 'when the repositories_token_exchange_project feature flag is enabled for another project only' do
        let_it_be(:enabled_project) { create(:project, :private, developers: user) }

        before_all do
          create(:project_repository, project: enabled_project, repository_uuid: SecureRandom.uuid)
        end

        before do
          stub_feature_flags(repositories_token_exchange_project: enabled_project)
        end

        it 'mints only for the enabled project', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: repositories_params)

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(json_response['error_description']).to eq('The audience is not enabled for this resource.')

          post(api(url, personal_access_token: pat),
            params: repositories_params.merge(resource: enabled_project.to_global_id.to_s))

          expect(response).to have_gitlab_http_status(:created)
        end
      end

      describe 'lifetime against the requesting credential', :freeze_time do
        let(:longest_params) { repositories_params.merge(expires_in: 15.minutes.to_i) }

        def granted_ttl
          token_claims['exp'] - token_claims['iat']
        end

        it 'does not outlive the OAuth token that requested it' do
          oauth_token = create(:oauth_access_token, resource_owner: user, scopes: [:api], expires_in: 600)

          post(api(url, oauth_access_token: oauth_token), params: longest_params)

          expect(granted_ttl).to eq(600)
        end

        it 'does not outlive the personal access token that requested it' do
          # Without a block: :freeze_time already stubs the clock and travels back.
          travel_to(Time.zone.parse('2026-10-24 23:50'))
          expiring_pat = create(:personal_access_token, user: user, expires_at: Date.new(2026, 10, 25))

          post(api(url, personal_access_token: expiring_pat), params: longest_params)

          expect(granted_ttl).to eq(10.minutes.to_i)
        end

        # Expirable compares the expiry date as midnight UTC, whatever the instance's time zone.
        it 'ends at midnight UTC of the expiry date in a zone behind UTC' do
          Time.use_zone('America/Los_Angeles') do
            travel_to(Time.utc(2026, 10, 24, 23, 50))
            expiring_pat = create(:personal_access_token, user: user, expires_at: Date.new(2026, 10, 25))

            post(api(url, personal_access_token: expiring_pat), params: longest_params)

            expect(granted_ttl).to eq(10.minutes.to_i)
          end
        end

        # An instance can allow personal access tokens with no expiry, which leave the audience's own limit.
        it 'keeps the audience limit for a personal access token that never expires' do
          stub_application_setting(require_personal_access_token_expiry: false)
          lasting_pat = create(:personal_access_token, user: user, expires_at: nil)

          post(api(url, personal_access_token: lasting_pat), params: longest_params)

          expect(granted_ttl).to eq(15.minutes.to_i)
        end

        it 'mints nothing for an OAuth token with no time left' do
          oauth_token = create(:oauth_access_token, resource_owner: user, scopes: [:api], expires_in: 600,
            created_at: 600.seconds.ago)

          post(api(url, oauth_access_token: oauth_token), params: repositories_params)

          expect(response).to have_gitlab_http_status(:unauthorized)
        end

        # Not yet for an audience with no resource, see #credential_ttl_ceiling!.
        it 'leaves an Artifact Registry token the audience limit' do
          oauth_token = create(:oauth_access_token, resource_owner: user, scopes: [:api], expires_in: 600)

          post(api(url, oauth_access_token: oauth_token), params: params.merge(expires_in: 1.hour.to_i))

          expect(granted_ttl).to eq(1.hour.to_i)
        end
      end
    end

    context 'when an Artifact Registry request also sends a resource and scope' do
      let_it_be(:project) { create(:project, :private, developers: user) }

      it 'ignores them', :aggregate_failures do
        post(api(url, personal_access_token: pat),
          params: params.merge(resource: project.to_global_id.to_s, scope: 'write'))

        expect(response).to have_gitlab_http_status(:created)
        expect(json_response).not_to have_key('scope')
        expect(token_claims).not_to have_key('authorization_details')
      end
    end

    context 'with a CI caller from a project in a linked group' do
      let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- linked groups come from the default organization
      let_it_be(:organizations) { create_list(:organization, 2) }
      let_it_be(:linking_organization) { organizations.first }
      let_it_be(:other_organization) { organizations.last }
      let_it_be(:linked_group) { create(:group, organization: default_organization) }
      let_it_be(:project) { create(:project, group: linked_group) }
      # No timeout: the :running trait starts the build in 2013, so a timeout would put its deadline in the past.
      let_it_be(:ci_build) do
        create(:ci_build, :running, pipeline: create(:ci_pipeline, project: project), project: project, user: user)
      end

      let_it_be(:ci_jwt_signing_key) { OpenSSL::PKey::RSA.generate(2048) }

      before_all do
        create(:organization_linked_group, organization: linking_organization, group: linked_group)

        organizations.each do |organization|
          create(:artifact_registry_namespace_mapping, organization: organization)
          create(:organization_user, organization: organization, user: user)
        end
      end

      context 'with a CI job token' do
        it 'mints for the linking organization', :aggregate_failures do
          post(api(url), params: params.merge(job_token: ci_build.token, organization_id: linking_organization.id))

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['gitlab']['origin_id']).to eq(linking_organization.uuid)
        end

        it 'returns not found when organization_id names another activated organization' do
          post(api(url), params: params.merge(job_token: ci_build.token, organization_id: other_organization.id))

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it 'returns not found when the flag is enabled for another organization only' do
          stub_feature_flags(artifact_registry_linked_group: other_organization)

          post(api(url), params: params.merge(job_token: ci_build.token, organization_id: linking_organization.id))

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it 'returns not found when the member sync of linked groups is off' do
          stub_organization_release(org_linked_group: false)

          post(api(url), params: params.merge(job_token: ci_build.token, organization_id: linking_organization.id))

          expect(response).to have_gitlab_http_status(:not_found)
        end

        # A transfer moves the root group first and its projects later.
        it 'mints for the linking organization when the linked group has moved in ahead of the project',
          :aggregate_failures do
          Group.id_in(linked_group.id).update_all(organization_id: linking_organization.id)

          post(api(url), params: params.merge(job_token: ci_build.token, organization_id: linking_organization.id))

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['gitlab']['origin_id']).to eq(linking_organization.uuid)
        end

        it 'returns not found for an unlinked project in the default organization' do
          unlinked_project = create(:project, group: create(:group, organization: default_organization))
          unlinked_build = create(:ci_build, :running, project: unlinked_project, user: user)

          post(api(url),
            params: params.merge(job_token: unlinked_build.token, organization_id: linking_organization.id))

          expect(response).to have_gitlab_http_status(:not_found)
        end

        # No other audience takes job tokens today, so one is opened to them to show the
        # linked group counts for Artifact Registry only.
        it 'returns not found for another audience that mints for the linking organization' do
          linking_user = create(:user, organization: linking_organization)
          linking_build = create(:ci_build, :running, project: project, user: linking_user)
          stub_feature_flags(token_exchange_autoflow_audience: linking_user)
          allow(::Authn::TokenExchange::Audience.find('gitlab-autoflow')).to receive(:job_token_allowed?)
            .and_return(true)

          post(api(url), params: { audience: 'gitlab-autoflow', job_token: linking_build.token })

          expect(response).to have_gitlab_http_status(:not_found)
          expect(json_response['message']).to eq('404 Organization Not Found')
        end
      end

      context 'with a CI/CD ID token' do
        let(:id_token) do
          Gitlab::Ci::JwtV2.for_build(ci_build, aud: "#{Gitlab.config.gitlab.url}/api/v4/token_exchange")
        end

        before do
          stub_application_setting(ci_jwt_signing_key: ci_jwt_signing_key.to_s)
        end

        def exchange(organization)
          post(api(url), params: params.merge(organization_id: organization.id),
            headers: { 'Authorization' => "Bearer #{id_token}" })
        end

        it 'mints for the linking organization', :aggregate_failures do
          exchange(linking_organization)

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['gitlab']['origin_id']).to eq(linking_organization.uuid)
        end

        it 'returns not found when organization_id names another activated organization' do
          exchange(other_organization)

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    it_behaves_like 'rate limited endpoint', rate_limit_key: :token_exchange do
      let(:current_user) { user }

      def request
        post(api(url, personal_access_token: pat), params: params)
      end

      def request_with_second_scope
        post(api(url, personal_access_token: second_pat), params: params)
      end
    end

    context 'when the caller is rate limited' do
      before do
        allow(::Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_return(true)
      end

      it 'does not track an issuance', :aggregate_failures do
        expect { post(api(url, personal_access_token: pat), params: params) }
          .not_to trigger_internal_events('issue_token_exchange_token')
        expect(response).to have_gitlab_http_status(:too_many_requests)
      end
    end

    context 'with an unknown audience' do
      it 'returns 400' do
        post(api(url, personal_access_token: pat), params: { audience: 'unknown' })

        expect(response).to have_gitlab_http_status(:bad_request)
      end

      it 'does not track an issuance' do
        expect { post(api(url, personal_access_token: pat), params: { audience: 'unknown' }) }
          .not_to trigger_internal_events('issue_token_exchange_token')
      end
    end

    context 'when token_exchange_autoflow_audience is disabled' do
      before do
        stub_feature_flags(token_exchange_autoflow_audience: false)
      end

      it 'still issues Artifact Registry tokens' do
        post(api(url, personal_access_token: pat), params: params)

        expect(response).to have_gitlab_http_status(:created)
      end
    end

    context 'with the gitlab-autoflow audience' do
      let(:params) { { audience: 'gitlab-autoflow' } }

      context 'when token_exchange_autoflow_audience is enabled for the caller' do
        before do
          stub_feature_flags(token_exchange_autoflow_audience: user)
        end

        it 'returns a token for AutoFlow on the account organization', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: params)

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['aud']).to eq(%w[gitlab-autoflow])
          expect(token_claims['sub']).to eq(user.to_global_id.to_s)
          expect(token_claims['gitlab']['origin_id']).to eq(user.organization.uuid)
        end

        it 'returns a token when organization_id names the account organization', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: params.merge(organization_id: user.organization.id))

          expect(response).to have_gitlab_http_status(:created)
          expect(token_claims['gitlab']['origin_id']).to eq(user.organization.uuid)
        end

        # `other` gets a mapping so the resolver would accept it for Artifact
        # Registry: only the AutoFlow rule can refuse it here.
        it 'returns not found when organization_id names another organization' do
          other = create(:organization)
          create(:organization_user, organization: other, user: user)
          create(:artifact_registry_namespace_mapping, organization: other)

          post(api(url, personal_access_token: pat), params: params.merge(organization_id: other.id))

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it 'tracks the issuance with the AutoFlow audience', :clean_gitlab_redis_shared_state do
          expect { post(api(url, personal_access_token: pat), params: params) }
            .to trigger_internal_events('issue_token_exchange_token')
            .with(category: 'InternalEventTracking', user: user, additional_properties: {
              label: 'gitlab-autoflow', property: 'pat'
            })
            .and not_increment_usage_metrics('counts.count_total_issue_token_exchange_token_for_artifact_registry')
        end

        context 'when the caller belongs to one Artifact Registry organization' do
          let_it_be(:ar_organization) { create(:organization) }

          before_all do
            create(:artifact_registry_namespace_mapping, organization: ar_organization)
            create(:organization_user, organization: ar_organization, user: user)
          end

          it 'keeps the account organization', :aggregate_failures do
            post(api(url, personal_access_token: pat), params: params)

            expect(response).to have_gitlab_http_status(:created)
            expect(token_claims['gitlab']['origin_id']).to eq(user.organization.uuid)
          end
        end

        context 'when the caller belongs to more than one Artifact Registry organization' do
          before do
            2.times do
              organization = create(:organization)
              create(:artifact_registry_namespace_mapping, organization: organization)
              create(:organization_user, organization: organization, user: user)
            end
          end

          it 'issues the token instead of refusing', :aggregate_failures do
            post(api(url, personal_access_token: pat), params: params)

            expect(response).to have_gitlab_http_status(:created)
            expect(token_claims['gitlab']['origin_id']).to eq(user.organization.uuid)
          end
        end

        # A job runs as the user who started it, so the flag would otherwise
        # reach anyone who can change that project's CI configuration.
        context 'with a CI job token' do
          let_it_be(:ci_build) { create(:ci_build, :running, user: user) }

          it 'refuses the exchange' do
            post(api(url), params: params.merge(job_token: ci_build.token))

            expect(response).to have_gitlab_http_status(:bad_request)
          end
        end

        # An ID token is issued to a job, so its `aud` must not reach AutoFlow either.
        context 'with a CI/CD ID token naming the AutoFlow service' do
          let_it_be(:ci_build) { create(:ci_build, :running, user: user) }
          let_it_be(:ci_jwt_signing_key) { OpenSSL::PKey::RSA.generate(2048) }

          before do
            stub_application_setting(ci_jwt_signing_key: ci_jwt_signing_key.to_s)
          end

          it 'refuses the exchange' do
            id_token = Gitlab::Ci::JwtV2.for_build(ci_build, aud: "#{Gitlab.config.gitlab.url}/api/v4/token_exchange")

            post(api(url), params: params, headers: { 'Authorization' => "Bearer #{id_token}" })

            expect(response).to have_gitlab_http_status(:bad_request)
          end
        end
      end

      context 'when token_exchange_autoflow_audience is enabled for another user only' do
        before do
          stub_feature_flags(token_exchange_autoflow_audience: second_user)
        end

        it 'refuses the caller like an unknown audience', :aggregate_failures do
          post(api(url, personal_access_token: pat), params: { audience: 'unknown' })
          unknown_audience_body = response.body

          post(api(url, personal_access_token: pat), params: params)

          expect(response).to have_gitlab_http_status(:bad_request)
          expect(response.body).to eq(unknown_audience_body)
        end
      end

      context 'when token_exchange_autoflow_audience is disabled' do
        before do
          stub_feature_flags(token_exchange_autoflow_audience: false)
        end

        it 'returns 400' do
          post(api(url, personal_access_token: pat), params: params)

          expect(response).to have_gitlab_http_status(:bad_request)
        end
      end
    end

    context 'without authentication' do
      it 'returns 401' do
        post(api(url), params: params)

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    context 'with a deploy token' do
      let_it_be(:deploy_token) { create(:deploy_token) }

      it 'returns 401 (deploy_token_allowed is intentionally not set)' do
        post(
          api(url),
          params: params,
          headers: { Gitlab::Auth::AuthFinders::DEPLOY_TOKEN_HEADER => deploy_token.token }
        )

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end
  end
end
