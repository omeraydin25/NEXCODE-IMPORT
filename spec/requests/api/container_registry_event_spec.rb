# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::ContainerRegistryEvent, feature_category: :container_registry do
  let(:events) { [{ action: 'push' }, { action: 'pull' }, { action: 'mount' }] }
  let(:registry_headers) do
    { 'Content-Type' => ::API::ContainerRegistryEvent::DOCKER_DISTRIBUTION_EVENTS_V1_JSON }
  end

  let(:base_event) do
    { target: { tag: 'latest', repository: project.full_path } }
  end

  describe 'POST /container_registry_event/events' do
    before do
      allow(Gitlab.config.registry).to receive(:notification_secret).and_return('secret_token')
    end

    shared_context 'with authorization header' do |token|
      let(:headers) { registry_headers.merge('Authorization' => token) }
    end

    def make_post_request(custom_events = events, custom_headers = headers)
      post api('/container_registry_event/events'),
        params: { events: custom_events }.to_json,
        headers: custom_headers
    end

    context 'with valid token' do
      let_it_be(:project) { create(:project) }

      include_context 'with authorization header', 'secret_token'

      it 'processes events successfully' do
        allow_next_instance_of(::ContainerRegistry::Event) do |event|
          next unless event.supported?

          expect(event).to receive(:handle!).once
          expect(event).to receive(:track!).once
        end

        make_post_request

        expect(response).to have_gitlab_http_status(:ok)
      end

      context 'with a user as the event actor' do
        let_it_be(:user) { create(:user) }

        let_it_be(:rsa_key) { OpenSSL::PKey::RSA.generate(3072) }

        let(:token) do
          JSONWebToken::RSAToken.new(rsa_key).tap do |token|
            token[:user_info] = { token_type: 'gitlab_or_ldap', username: user.username, user_id: user.id }
          end
        end

        let(:actor_event) do
          base_event.merge(
            action: 'push',
            actor: { user_type: 'gitlab_or_ldap', name: user.username, user: token.encoded }
          )
        end

        before do
          allow(JSONWebToken::RSAToken).to receive(:cached_key).and_return(rsa_key)
        end

        it 'sets the user in the application context while handling the event', :aggregate_failures do
          context_users = []

          allow_next_instance_of(::ContainerRegistry::Event) do |event|
            allow(event).to receive(:handle!) do
              context_users << [
                Gitlab::ApplicationContext.current_context_attribute(:user),
                Gitlab::ApplicationContext.current_context_attribute(Labkit::Fields::GL_USER_ID)
              ]
            end
          end

          make_post_request([actor_event])

          expect(response).to have_gitlab_http_status(:ok)
          expect(context_users).to eq([[user.username, user.id]])
        end

        context 'when the user no longer exists' do
          before do
            token[:user_info] = {
              token_type: 'gitlab_or_ldap', username: 'deleted-user', user_id: non_existing_record_id
            }
          end

          it 'still handles the event', :aggregate_failures do
            expect_next_instance_of(::ContainerRegistry::Event) do |event|
              expect(event).to receive(:handle!)
            end

            make_post_request([actor_event])

            expect(response).to have_gitlab_http_status(:not_found)
          end
        end
      end

      context 'with a deploy token as the event actor' do
        let_it_be(:deploy_token) { create(:deploy_token, projects: [project]) }

        let_it_be(:rsa_key) { OpenSSL::PKey::RSA.generate(3072) }

        let(:token) do
          JSONWebToken::RSAToken.new(rsa_key).tap do |token|
            token[:user_info] = {
              token_type: 'deploy_token', username: deploy_token.username, deploy_token_id: deploy_token.id
            }
          end
        end

        let(:actor_event) do
          base_event.merge(
            action: 'push',
            actor: { user_type: 'deploy_token', name: deploy_token.username, user: token.encoded }
          )
        end

        before do
          allow(JSONWebToken::RSAToken).to receive(:cached_key).and_return(rsa_key)
        end

        it 'keeps the client_id set by the API context', :aggregate_failures do
          client_ids = []

          allow_next_instance_of(::ContainerRegistry::Event) do |event|
            allow(event).to receive(:handle!) do
              client_ids << Gitlab::ApplicationContext.current_context_attribute(:client_id).to_s
            end
          end

          make_post_request([actor_event])

          expect(response).to have_gitlab_http_status(:ok)
          expect(client_ids).to eq(['ip/127.0.0.1'])
        end
      end

      context 'without a user as the event actor' do
        it 'keeps the client_id set by the API context', :aggregate_failures do
          client_ids = []

          allow_next_instance_of(::ContainerRegistry::Event) do |event|
            allow(event).to receive(:handle!) do
              client_ids << Gitlab::ApplicationContext.current_context_attribute(:client_id).to_s
            end
          end

          make_post_request([base_event.merge(action: 'push')])

          expect(response).to have_gitlab_http_status(:ok)
          expect(client_ids).to eq(['ip/127.0.0.1'])
        end
      end

      context 'with project statistics update events' do
        let(:project_events) do
          [
            base_event.merge(action: 'push'),
            base_event.merge(action: 'delete')
          ]
        end

        it 'enqueues project statistics updates' do
          expect(ProjectCacheWorker)
            .to receive(:perform_async)
                  .with(project.id, [], %w[container_registry_size])
                  .twice.and_call_original

          expect { make_post_request(project_events) }
            .to change { ProjectCacheWorker.jobs.size }.from(0).to(1)
        end
      end

      context 'with invalid repository path' do
        before do
          allow(ContainerRegistry::Path)
            .to receive(:new)
                  .and_raise(ContainerRegistry::Path::InvalidRegistryPathError.new('Invalid registry path'))
        end

        it 'returns bad request status with error message' do
          make_post_request([base_event.merge(action: 'push')])

          expect(response).to have_gitlab_http_status(:bad_request)
          puts "PPP - #{json_response}"
          expect(json_response['message']).to eq('Invalid repository path')
        end
      end
    end

    context 'with invalid token' do
      include_context 'with authorization header', 'invalid_token'

      it 'returns unauthorized status' do
        make_post_request

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end
  end
end
