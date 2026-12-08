# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Organizations::Transfer::UsersService, :aggregate_failures, feature_category: :organization do
  let_it_be(:old_organization, freeze: false) { create(:organization) }
  let_it_be(:new_organization) { create(:organization) }
  let_it_be_with_refind(:group) { create(:group, organization: old_organization) }

  let(:users) { group.users_with_descendants }
  let(:service) { described_class.new(users: users, new_organization: new_organization) }

  describe '#execute', :eager_load do
    # migratable_models is memoized per process; a spec without :eager_load may have built it first.
    before do
      described_class.clear_memoization(:migratable_models)
    end

    shared_context 'with transferred and non-group users' do
      let_it_be_with_refind(:user1) { create(:user, organization: old_organization) }
      let_it_be_with_refind(:non_group_user) { create(:user, organization: old_organization) }

      before_all do
        group.add_developer(user1)
      end
    end

    shared_context 'with personal snippet setup' do
      include_context 'with transferred and non-group users'

      let_it_be_with_refind(:personal_snippet) do
        create(:personal_snippet, author: user1, organization: old_organization)
      end

      let_it_be_with_refind(:non_group_snippet) do
        create(:personal_snippet, author: non_group_user, organization: old_organization)
      end
    end

    context 'with workforce people matched to a transferred user' do
      include_context 'with transferred and non-group users'

      let_it_be(:group_person) do
        create(:workforce_person, hierarchy: create(:workforce_hierarchy, group: group), user: user1)
      end

      let_it_be(:organization_person) do
        create(:workforce_person,
          hierarchy: create(:workforce_hierarchy, :instance_level, organization: old_organization), user: user1)
      end

      it 'does not change the people' do
        expect(service.execute).to be_success

        expect(group_person.reload).to have_attributes(group_id: group.id, organization_id: nil, user_id: user1.id)
        expect(organization_person.reload)
          .to have_attributes(group_id: nil, organization_id: old_organization.id, user_id: user1.id)
      end
    end

    context 'with personal snippet repository states' do
      include_context 'with personal snippet setup'

      before_all do
        Users::Internal.in_organization(old_organization).ghost
      end

      before do
        service.prepare_bots
      end

      it 'updates snippet_organization_id for personal snippet repository states of transferred users' do
        snippet_repo = create(:snippet_repository, snippet: personal_snippet)
        repository_state = create(:geo_snippet_repository_state, snippet_repository: snippet_repo)

        service.execute

        expect(repository_state.reload.snippet_organization_id).to eq(new_organization.id)
      end

      it 'does not update snippet repository states for users not in the group' do
        non_group_repo = create(:snippet_repository, snippet: non_group_snippet)
        non_group_state = create(:geo_snippet_repository_state, snippet_repository: non_group_repo)

        expect { service.execute }.not_to change { non_group_state.reload.snippet_organization_id }
      end
    end

    context 'with personal snippet uploads' do
      include_context 'with personal snippet setup'

      context 'for snippet_uploads' do
        it 'updates organization_id for snippet uploads of transferred users' do
          upload = create(:upload, :with_file, model: personal_snippet)
          snippet_upload = Geo::PersonalSnippetUpload.find(upload.id)

          expect(snippet_upload.organization_id).to eq(old_organization.id)

          service.execute

          expect(snippet_upload.reload.organization_id).to eq(new_organization.id)
        end

        it 'does not update snippet uploads for users not in the group' do
          upload = create(:upload, :with_file, model: non_group_snippet)
          snippet_upload = Geo::PersonalSnippetUpload.find(upload.id)

          expect { service.execute }.not_to change { snippet_upload.reload.organization_id }
        end
      end

      context 'for personal_snippet_upload_states' do
        it 'updates organization_id for snippet upload states of transferred users' do
          upload = create(:upload, :with_file, model: personal_snippet)
          snippet_upload = Geo::PersonalSnippetUpload.find(upload.id)
          state = snippet_upload.personal_snippet_upload_state
          state.verification_state = 1
          state.save!
          state.reload

          expect(state.organization_id).to eq(old_organization.id)

          service.execute

          expect(state.reload.organization_id).to eq(new_organization.id)
        end

        it 'does not update snippet upload states for users not in the group' do
          upload = create(:upload, :with_file, model: non_group_snippet)
          snippet_upload = Geo::PersonalSnippetUpload.find(upload.id)
          state = snippet_upload.personal_snippet_upload_state
          state.verification_state = 1
          state.save!

          expect { service.execute }.not_to change { state.reload.organization_id }
        end
      end

      context 'when batching snippet upload updates' do
        include_context 'with transfer batch size of 1'

        let(:execute_service) { service.execute }
        let(:expected_batch_queries) do
          {
            'snippet_uploads' => 3,
            'personal_snippet_upload_states' => 3
          }
        end

        before do
          3.times do
            snippet = create(:personal_snippet, author: user1, organization: old_organization)
            upload = create(:upload, :with_file, model: snippet)
            snippet_upload = Geo::PersonalSnippetUpload.find(upload.id)
            state = snippet_upload.personal_snippet_upload_state
            state.verification_state = 1
            state.save!
          end
        end

        it_behaves_like 'generates batched transfer queries'
      end
    end

    context 'with abuse report upload states' do
      include_context 'with transferred and non-group users'

      it 'updates organization_id for upload states of transferred reports' do
        state = upload_state_for(create(:abuse_report, reporter: user1, organization: old_organization))

        expect(state.organization_id).to eq(old_organization.id)

        service.execute

        expect(state.reload.organization_id).to eq(new_organization.id)
      end

      it 'does not update upload states of reports filed by users not in the group' do
        state = upload_state_for(create(:abuse_report, reporter: non_group_user, organization: old_organization))

        expect { service.execute }.not_to change { state.reload.organization_id }
      end

      def upload_state_for(abuse_report)
        upload = create(:upload, model: abuse_report, uploader: 'AttachmentUploader', mount_point: :screenshot)
        state = ::Geo::AbuseReportUpload.find(upload.id).abuse_report_upload_state
        state.save! unless state.persisted?

        state.reload
      end
    end

    context 'with user uploads' do
      include_context 'with transferred and non-group users'

      it 'updates organization_id for user uploads of transferred users' do
        upload = create(:upload, :with_file, model: user1)
        user_upload = Geo::UserUpload.find(upload.id)

        expect(user_upload.organization_id).to eq(old_organization.id)

        service.execute

        expect(user_upload.reload.organization_id).to eq(new_organization.id)
      end

      it 'does not update user uploads for users not in the group' do
        upload = create(:upload, :with_file, model: non_group_user)
        user_upload = Geo::UserUpload.find(upload.id)

        expect { service.execute }.not_to change { user_upload.reload.organization_id }
      end

      context 'when batching user upload updates' do
        include_context 'with transfer batch size of 1'

        let(:execute_service) { service.execute }
        let(:expected_batch_queries) { { 'user_uploads' => 3 } }

        before do
          3.times { create(:upload, :with_file, model: user1) }
        end

        it_behaves_like 'generates batched transfer queries'
      end
    end

    context 'with custom dashboard versions' do
      include_context 'with transferred and non-group users'

      # Owned by its dashboard; GroupsService transfers it, so the user service must not.
      it 'does not update dashboard versions updated by transferred users' do
        dashboard = create(:dashboard, organization: old_organization)
        version = create(:dashboard_version, dashboard: dashboard, updated_by: user1,
          organization: old_organization)

        expect { service.execute }.not_to change { version.reload.organization_id }
      end
    end

    context 'with AI catalog items' do
      include_context 'with transferred and non-group users'

      # Owned by their item; GroupsService transfers them, so the user service must not.
      it 'does not update item versions, dependencies, or stars for transferred users' do
        item = create(:ai_catalog_item, :flow, organization: old_organization)
        version = create(:ai_catalog_item_version, :for_flow, item: item, created_by: user1,
          organization: old_organization)
        dependency = create(:ai_catalog_item_version_dependency, ai_catalog_item_version: version,
          organization: old_organization)
        star = create(:ai_catalog_item_star, item: item, user: user1, organization: old_organization)

        service.execute

        expect(version.reload.organization_id).to eq(old_organization.id)
        expect(dependency.reload.organization_id).to eq(old_organization.id)
        expect(star.reload.organization_id).to eq(old_organization.id)
      end
    end

    context 'with AI catalog MCP servers' do
      include_context 'with transferred and non-group users'

      it 'does not update MCP servers, user connections, or blocks for transferred users' do
        server = create(:ai_catalog_mcp_server, organization: old_organization, created_by: user1)
        connection = create(:ai_catalog_mcp_servers_user, mcp_server: server, user: user1)
        block = create(:ai_catalog_mcp_server_block, mcp_server: server, organization: old_organization,
          namespace: group, created_by: user1)

        service.execute

        expect(server.reload.organization_id).to eq(old_organization.id)
        expect(connection.reload.organization_id).to eq(old_organization.id)
        expect(block.reload.organization_id).to eq(old_organization.id)
      end
    end

    context 'with AI conversation messages' do
      let_it_be_with_refind(:user1) { create(:user, organization: old_organization) }
      let_it_be_with_refind(:non_group_user) { create(:user, organization: old_organization) }

      before_all do
        group.add_developer(user1)
        Users::Internal.in_organization(old_organization).ghost
      end

      before do
        service.prepare_bots
      end

      it 'updates organization_id for AI conversation messages of transferred users' do
        thread = create(:ai_conversation_thread, user: user1, organization: old_organization)
        message = create(:ai_conversation_message, thread: thread, organization: old_organization)

        service.execute

        expect(message.reload.organization_id).to eq(new_organization.id)
      end

      it 'does not update AI conversation messages for users not in the group' do
        thread = create(:ai_conversation_thread, user: non_group_user, organization: old_organization)
        message = create(:ai_conversation_message, thread: thread, organization: old_organization)

        expect { service.execute }.not_to change { message.reload.organization_id }
      end

      it 'does not update AI conversation messages from a different organization' do
        other_org = create(:organization)
        thread = create(:ai_conversation_thread, user: user1, organization: other_org)
        message = create(:ai_conversation_message, thread: thread, organization: other_org)

        expect { service.execute }.not_to change { message.reload.organization_id }
      end

      context 'when batching message updates' do
        include_context 'with transfer batch size of 1'

        let_it_be_with_refind(:user2) { create(:user, organization: old_organization) }
        let_it_be_with_refind(:user3) { create(:user, organization: old_organization) }
        let(:execute_service) { service.execute }
        let(:expected_batch_queries) do
          { 'ai_conversation_messages' => 3 }
        end

        let!(:message1) do
          thread = create(:ai_conversation_thread, user: user1, organization: old_organization)
          create(:ai_conversation_message, thread: thread, organization: old_organization)
        end

        let!(:message2) do
          thread = create(:ai_conversation_thread, user: user2, organization: old_organization)
          create(:ai_conversation_message, thread: thread, organization: old_organization)
        end

        let!(:message3) do
          thread = create(:ai_conversation_thread, user: user3, organization: old_organization)
          create(:ai_conversation_message, thread: thread, organization: old_organization)
        end

        before_all do
          group.add_developer(user2)
          group.add_developer(user3)
        end

        it 'processes all records across multiple batches' do
          service.execute

          expect(message1.reload.organization_id).to eq(new_organization.id)
          expect(message2.reload.organization_id).to eq(new_organization.id)
          expect(message3.reload.organization_id).to eq(new_organization.id)
        end

        it_behaves_like 'generates batched transfer queries'

        context 'when a single thread has more messages than the batch size' do
          let(:expected_batch_queries) do
            { 'ai_conversation_messages' => 5 }
          end

          let!(:extra_message1) do
            create(:ai_conversation_message, thread: message1.thread, organization: old_organization)
          end

          let!(:extra_message2) do
            create(:ai_conversation_message, thread: message1.thread, organization: old_organization)
          end

          it 'updates all messages in the thread across batches' do
            service.execute

            expect(extra_message1.reload.organization_id).to eq(new_organization.id)
            expect(extra_message2.reload.organization_id).to eq(new_organization.id)
          end

          it_behaves_like 'generates batched transfer queries'
        end
      end
    end

    context 'with user upload states' do
      include_context 'with transferred and non-group users'

      it 'updates organization_id for user upload states of transferred users' do
        upload = create(:upload, :with_file, model: user1)
        state = Geo::UserUpload.find(upload.id).user_upload_state
        state.update!(verification_state: 1)

        expect(state.reload.organization_id).to eq(old_organization.id)

        service.execute

        expect(state.reload.organization_id).to eq(new_organization.id)
      end

      it 'does not update user upload states for users not in the group' do
        upload = create(:upload, :with_file, model: non_group_user)
        state = Geo::UserUpload.find(upload.id).user_upload_state
        state.update!(verification_state: 1)

        expect { service.execute }.not_to change { state.reload.organization_id }
      end

      context 'when batching user upload state updates' do
        include_context 'with transfer batch size of 1'

        let(:execute_service) { service.execute }
        let(:expected_batch_queries) { { 'user_upload_states' => 3 } }

        before do
          3.times do
            upload = create(:upload, :with_file, model: user1)
            Geo::UserUpload.find(upload.id).user_upload_state.update!(verification_state: 1)
          end
        end

        it_behaves_like 'generates batched transfer queries'
      end
    end

    context 'with AI token daily usages' do
      include_context 'with transferred and non-group users'

      let_it_be(:user1_namespace) { create(:namespace, owner: user1, organization: old_organization) }
      let_it_be(:non_group_namespace) { create(:namespace, owner: non_group_user, organization: old_organization) }

      def create_usage(user:, traversal_ids: [], organization: old_organization, **attributes)
        create(:ai_token_daily_usage, user: user, traversal_ids: traversal_ids, organization: organization,
          **attributes)
      end

      it 'updates organization_id for rows of transferred users with no namespace' do
        usage = create_usage(user: user1)

        service.execute

        expect(usage.reload.organization_id).to eq(new_organization.id)
      end

      it 'does not update rows of transferred users with a namespace' do
        usage = create_usage(user: user1, traversal_ids: group.traversal_ids)

        expect { service.execute }.not_to change { usage.reload.organization_id }
      end

      it 'updates organization_id for rows under the personal namespace of transferred users' do
        usage = create_usage(user: user1, traversal_ids: user1_namespace.traversal_ids)

        service.execute

        expect(usage.reload.organization_id).to eq(new_organization.id)
      end

      it 'updates organization_id for rows under a personal project of transferred users' do
        project = create(:project, namespace: user1_namespace, organization: old_organization)
        usage = create_usage(user: non_group_user, traversal_ids: project.project_namespace.traversal_ids)

        service.execute

        expect(usage.reload.organization_id).to eq(new_organization.id)
      end

      it 'does not update rows under the personal namespace of users not in the group' do
        usage = create_usage(user: non_group_user, traversal_ids: non_group_namespace.traversal_ids)

        expect { service.execute }.not_to change { usage.reload.organization_id }
      end

      it 'does not update rows of users not in the group' do
        usage = create_usage(user: non_group_user)

        expect { service.execute }.not_to change { usage.reload.organization_id }
      end

      it 'does not update rows from a different organization' do
        usage = create_usage(user: user1, organization: create(:organization))

        expect { service.execute }.not_to change { usage.reload.organization_id }
      end
    end
  end
end
