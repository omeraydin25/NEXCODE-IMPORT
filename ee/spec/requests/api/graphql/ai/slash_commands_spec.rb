# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Getting Duo Chat slash commands', feature_category: :chat_engine do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let(:url) { 'https://gitlab.com/some/path' }

  let(:query) do
    <<~GQL
      query($url: String!) {
        aiSlashCommands(url: $url) {
          name
          description
          shouldSubmit
        }
      }
    GQL
  end

  let(:slash_command_data) { graphql_data['aiSlashCommands'] }
  let(:mock_commands) do
    [
      { name: _('/reset'), description: _('Reset conversation and ignore previous messages.'), should_submit: true },
      { name: _('/clear'), description: _('Delete all messages in the current conversation.'), should_submit: true },
      { name: _('/help'), description: _('Learn what Duo Chat can do.'), should_submit: true }
    ]
  end

  before do
    allow_next_instance_of(Ai::SlashCommandsService) do |service|
      allow(service).to receive(:available_commands).and_return(mock_commands)
    end
  end

  it 'returns available slash commands' do
    post_graphql(query, current_user: user, variables: { url: url })

    expect(response).to have_gitlab_http_status(:success)

    expected_commands = mock_commands.map do |cmd|
      cmd.transform_keys { |k| k.to_s.camelize(:lower) }
    end

    expect(slash_command_data).to match_array(expected_commands)
  end

  context 'when the service raises an exception' do
    let(:error_message) { 'An error occurred while fetching slash commands' }

    before do
      allow_next_instance_of(Ai::SlashCommandsService) do |service|
        allow(service).to receive(:available_commands).and_raise(StandardError, error_message)
      end
    end

    it 'returns an error in the response' do
      post_graphql(query, current_user: user, variables: { url: url })

      expect(response).to have_gitlab_http_status(:error)
      expect(graphql_errors).to contain_exactly(
        hash_including('message' => a_string_including(error_message))
      )
    end
  end

  context 'with a granular token' do
    let(:boundary_object) { :user }
    let(:request) { post_graphql(query, variables: { url: url }, token: { personal_access_token: pat }) }

    it_behaves_like 'authorizing granular token permissions for GraphQL', :create_chat_completion

    it 'returns the slash command names to a token that can create chat completions', :aggregate_failures do
      pat = create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(:user),
        permissions: :create_chat_completion)

      post_graphql(query, variables: { url: url }, token: { personal_access_token: pat })

      expect_graphql_errors_to_be_empty
      expect(slash_command_data.pluck('name')).to match_array(mock_commands.pluck(:name))
    end
  end
end
