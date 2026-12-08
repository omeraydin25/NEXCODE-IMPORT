# frozen_string_literal: true

require 'spec_helper'
require 'mime/types'

RSpec.describe API::Commits, feature_category: :source_code_management do
  include ProjectForksHelper
  include SessionHelpers
  include WorkhorseHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository, creator: user, path: 'my.project') }
  let_it_be(:guest) { create(:user, guest_of: project) }

  let(:project_id) { project.id }
  let(:group) { create(:group, :public) }
  let(:inherited_guest) { create(:user, guest_of: group) }

  before do
    project.add_maintainer(user)
  end

  describe 'POST /projects/:id/repository/commits' do
    include_context 'for workhorse body uploads'

    let_it_be(:file_path_sequencer) { FactoryBot::Sequence.new(:new_file_path) { |n| "files/test/#{n}.rb" } }
    let!(:url) { api("/projects/#{project_id}/repository/commits", user) }
    let(:params) do
      {
        branch: 'master',
        commit_message: 'message',
        actions: [
          {
            action: 'create',
            file_path: '/test.rb',
            content: 'puts 8'
          }
        ]
      }
    end

    context 'with form encoding' do
      let(:body_encoding) { :form }

      it_behaves_like 'commits API param validations'
      it_behaves_like 'commits API update actions'
      it_behaves_like 'commits API multiple operations'
      it_behaves_like 'commits API chmod actions'
      it_behaves_like 'commits API committing into a fork as a maintainer'

      context 'for create actions' do
        let(:new_branch_name) { 'form-patch' }

        it_behaves_like 'commits API create actions'
      end

      context 'for delete actions' do
        let(:file_to_delete) { 'README.md' }

        it_behaves_like 'commits API delete actions'
      end

      context 'for move actions' do
        let(:file_path) { 'Gemfile_2.zip' }
        let(:previous_path) { 'Gemfile.zip' }

        it_behaves_like 'commits API move actions'
      end

      context 'with an invalid form encoding' do
        context 'with a query limit error' do
          it 'returns bad request' do
            allow(Rack::Utils).to receive(:parse_nested_query).and_call_original
            expect(Rack::Utils).to receive(:parse_nested_query).with("").and_raise(Rack::QueryParser::QueryLimitError)

            workhorse_body_upload(url, {})

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['message']).to include('Invalid form data exceeded query limit')
          end
        end

        context 'with a parameter type error' do
          it 'returns bad request' do
            allow(Rack::Utils).to receive(:parse_nested_query).and_call_original
            expect(Rack::Utils).to receive(:parse_nested_query).with("").and_raise(Rack::QueryParser::ParameterTypeError)

            workhorse_body_upload(url, {})

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['message']).to include('Invalid parameter type')
          end
        end

        context 'with a invalid parameter error' do
          it 'returns bad request' do
            allow(Rack::Utils).to receive(:parse_nested_query).and_call_original
            expect(Rack::Utils).to receive(:parse_nested_query).with("").and_raise(Rack::QueryParser::InvalidParameterError)

            workhorse_body_upload(url, {})

            expect(response).to have_gitlab_http_status(:bad_request)
            expect(json_response['message']).to include('Invalid parameter')
          end
        end
      end
    end
  end
end
