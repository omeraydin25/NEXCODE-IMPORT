# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Quality::TestCasesController, feature_category: :quality_management do
  let_it_be(:project) { create(:project) }
  let_it_be(:non_member) { create(:user) }
  let_it_be(:guest) { create(:project_member, :guest, project: project).user }
  let_it_be(:reporter) { create(:project_member, :reporter, project: project).user }

  shared_examples_for 'test case action' do |template|
    context 'with authorized user' do
      before do
        sign_in(authorized_user)
      end

      context 'when feature is available' do
        before do
          stub_licensed_features(quality_management: true)
        end

        it 'renders the template' do
          subject

          expect(response).to have_gitlab_http_status(:ok)
          expect(response).to render_template(template)
        end
      end

      context 'when feature is not available' do
        before do
          stub_licensed_features(quality_management: false)
        end

        it 'returns 404' do
          subject

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'with unauthorized user' do
      before do
        sign_in(unauthorized_user)
      end

      context 'when feature is available' do
        before do
          stub_licensed_features(quality_management: true)
        end

        it 'returns 404' do
          subject

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'with anonymous user' do
      it 'returns 302' do
        subject

        expect(response).to have_gitlab_http_status(:found)
        expect(response).to redirect_to(new_user_session_path)
      end
    end
  end

  describe 'GET' do
    describe '#index' do
      let_it_be(:authorized_user) { guest }
      let_it_be(:unauthorized_user) { non_member }

      subject(:perform_request) { get :index, params: { namespace_id: project.namespace, project_id: project } }

      it_behaves_like 'test case action', :index
    end

    describe '#new' do
      let_it_be(:authorized_user) { reporter }
      let_it_be(:unauthorized_user) { guest }

      subject(:perform_request) { get :new, params: { namespace_id: project.namespace, project_id: project } }

      it_behaves_like 'test case action', :new
    end

    describe '#show' do
      let_it_be(:authorized_user) { guest }
      let_it_be(:unauthorized_user) { non_member }
      let_it_be(:test_case) { create(:quality_test_case, project: project) }

      subject(:perform_request) do
        get :show, params: { namespace_id: project.namespace, project_id: project, id: test_case }
      end

      context 'when the work_item_test_case_migration feature flag is disabled' do
        before do
          stub_feature_flags(work_item_test_case_migration: false)
        end

        it_behaves_like 'test case action', :show
      end

      context 'when the work_item_test_case_migration feature flag is enabled' do
        before do
          stub_licensed_features(quality_management: true)
          sign_in(authorized_user)
        end

        it 'redirects to the work item page and keeps the query parameters' do
          get :show, params: { namespace_id: project.namespace, project_id: project, id: test_case, foo: 'bar' }

          expect(response).to redirect_to(project_work_item_path(project, test_case.iid, foo: 'bar'))
        end

        it 'returns 404 when the test case is not found' do
          get :show, params: { namespace_id: project.namespace, project_id: project, id: non_existing_record_iid }

          expect(response).to have_gitlab_http_status(:not_found)
        end

        it 'returns 404 for an unauthorized user' do
          sign_in(unauthorized_user)

          perform_request

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when feature is enabled and user has access' do
        before do
          stub_licensed_features(quality_management: true)
          stub_feature_flags(work_item_test_case_migration: false)
          sign_in(authorized_user)
        end

        it 'assigns test case related variables' do
          perform_request

          expect(assigns(:test_case)).to eq(test_case)
          expect(assigns(:issuable_sidebar)).to be_present
        end

        context 'when test case is not found' do
          let(:test_case) { non_existing_record_id }

          it 'returns 404' do
            perform_request

            expect(response).to have_gitlab_http_status(:not_found)
          end
        end
      end
    end
  end
end
