# frozen_string_literal: true

require 'rubocop_spec_helper'
require_relative '../../../../rubocop/cop/rspec/api_list_query_count'

RSpec.describe RuboCop::Cop::RSpec::ApiListQueryCount, feature_category: :api do
  it 'flags a spec that checks pagination headers but never counts queries' do
    expect_offense(<<~RUBY)
      it 'lists labels' do
        get api('/labels', user)

        expect(response).to include_pagination_headers
                            ^^^^^^^^^^^^^^^^^^^^^^^^^^ This spec tests a list endpoint but never counts queries. [...]
        expect(response).to include_limited_pagination_headers
      end
    RUBY
  end

  it 'flags limited pagination headers' do
    expect_offense(<<~RUBY)
      expect(response).to include_limited_pagination_headers
                          ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ This spec tests a list endpoint but never counts queries. [...]
    RUBY
  end

  it 'flags an ApiHelpers method that checks pagination headers' do
    expect_offense(<<~RUBY)
      expect_paginated_array_response(label.id)
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ This spec tests a list endpoint but never counts queries. [...]
    RUBY
  end

  it 'does not flag an empty file' do
    expect_no_offenses('')
  end

  it 'does not flag a spec without pagination headers' do
    expect_no_offenses(<<~RUBY)
      expect(response).to have_gitlab_http_status(:ok)
    RUBY
  end

  shared_examples 'counts queries' do |snippet|
    it "does not flag a spec that uses #{snippet}" do
      expect_no_offenses(<<~RUBY)
        expect(response).to include_pagination_headers

        #{snippet}
      RUBY
    end
  end

  it_behaves_like 'counts queries', 'control = ActiveRecord::QueryRecorder.new { get_list }'
  it_behaves_like 'counts queries', 'control = ::ActiveRecord::QueryRecorder.new { get_list }'
  it_behaves_like 'counts queries', 'expect { get_list }.not_to exceed_query_limit(control)'
  it_behaves_like 'counts queries', 'expect { get_list }.not_to exceed_all_query_limit(control)'
  it_behaves_like 'counts queries', 'expect { get_list }.to issue_same_number_of_queries_as(control)'
  it_behaves_like 'counts queries', 'expect { get_list }.to match_query_count(control)'
  it_behaves_like 'counts queries', "it_behaves_like 'a REST list endpoint without N+1 queries'"
  it_behaves_like 'counts queries', "include_examples 'N+1 query check'"

  context 'with GET route blocks' do
    it 'flags a route whose only query count is in another route block' do
      expect_offense(<<~'RUBY')
        describe 'GET /projects/:id/labels' do
          it { expect(response).to include_pagination_headers }
                                   ^^^^^^^^^^^^^^^^^^^^^^^^^^ This spec tests a list endpoint but never counts queries. [...]
        end

        describe "GET /projects/#{id}/milestones" do
          it { expect(response).to include_pagination_headers }

          it_behaves_like 'a REST list endpoint without N+1 queries'
        end
      RUBY
    end

    it 'flags a route whose only query count is in a block for another HTTP method' do
      expect_offense(<<~RUBY)
        describe 'GET /projects/:id/groups' do
          it { expect(response).to include_pagination_headers }
                                   ^^^^^^^^^^^^^^^^^^^^^^^^^^ This spec tests a list endpoint but never counts queries. [...]
        end

        describe 'POST /projects/:id/import_project_members/:project_id' do
          it { expect { post_request }.not_to exceed_query_limit(control) }
        end
      RUBY
    end

    it 'does not flag a route counted in a nested block' do
      expect_no_offenses(<<~RUBY)
        RSpec.describe 'GET /projects/:id/labels' do
          it { expect(response).to include_pagination_headers }

          context 'with many labels' do
            it_behaves_like 'a REST list endpoint without N+1 queries'
          end
        end
      RUBY
    end

    it 'does not flag a route counted in another block with the same description' do
      expect_no_offenses(<<~RUBY)
        describe 'GET /projects/:id/labels' do
          it { expect(response).to include_pagination_headers }
        end

        context 'GET /projects/:id/labels' do
          it_behaves_like 'a REST list endpoint without N+1 queries'
        end
      RUBY
    end

    it 'does not flag routes when the file counts queries outside any route block' do
      expect_no_offenses(<<~RUBY)
        describe 'GET /projects/:id/labels' do
          it { expect(response).to include_pagination_headers }
        end

        it_behaves_like 'a REST list endpoint without N+1 queries'
      RUBY
    end

    it 'does not flag pagination outside route blocks when the file counts queries' do
      expect_no_offenses(<<~RUBY)
        shared_examples 'a paginated list' do
          it { expect(response).to include_pagination_headers }
        end

        describe 'GET /projects/:id/labels' do
          it_behaves_like 'a REST list endpoint without N+1 queries'
        end
      RUBY
    end
  end

  it 'flags a spec whose only shared example is not about N+1 queries' do
    expect_offense(<<~RUBY)
      it_behaves_like 'a paginated endpoint'

      expect(response).to include_pagination_headers
                          ^^^^^^^^^^^^^^^^^^^^^^^^^^ This spec tests a list endpoint but never counts queries. [...]
    RUBY
  end
end
