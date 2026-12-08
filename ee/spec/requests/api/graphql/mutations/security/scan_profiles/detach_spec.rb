# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'SecurityScanProfileDetach', feature_category: :security_testing_configuration do
  include GraphqlHelpers

  let_it_be(:current_user) { create(:user) }
  let_it_be(:root_group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: root_group) }
  let_it_be(:another_root_group) { create(:group) }
  let_it_be(:project1) { create(:project, namespace: root_group) }
  let_it_be(:project2) { create(:project, namespace: root_group) }
  let_it_be(:subgroup_project) { create(:project, namespace: subgroup) }
  let_it_be(:group1) { create(:group, parent: root_group) }
  let_it_be(:profile) do
    create(:security_scan_profile,
      namespace: root_group,
      scan_type: :secret_detection,
      name: 'Test Profile')
  end

  let(:security_scan_profile_id) { profile.to_global_id.to_s }
  let(:project_ids) { [project1.to_global_id.to_s, project2.to_global_id.to_s] }
  let(:group_ids) { nil }

  let(:mutation) do
    graphql_mutation(
      :security_scan_profile_detach,
      {
        security_scan_profile_id: security_scan_profile_id,
        project_ids: project_ids,
        group_ids: group_ids
      }.compact
    )
  end

  def mutation_result
    graphql_mutation_response(:security_scan_profile_detach)
  end

  describe 'GraphQL mutation' do
    before do
      stub_licensed_features(security_scan_profiles: true)
    end

    context 'when user does not have permission' do
      context 'when user does not have permission to any project or group' do
        it_behaves_like 'a mutation that returns a top-level access error'
      end

      context 'when user does not have permission to some project or group' do
        before_all do
          subgroup.add_maintainer(current_user)
        end

        let(:group_ids) { [root_group.to_global_id.to_s] }

        it_behaves_like 'a mutation that returns a top-level access error'
      end
    end

    context 'when user has permission' do
      before_all do
        root_group.add_maintainer(current_user)
      end

      context 'when security_scan_profiles feature is not available' do
        before do
          stub_licensed_features(security_scan_profiles: false)
        end

        it_behaves_like 'a mutation that returns a top-level access error'
      end

      describe 'granular token authorization' do
        context 'when every target is a project' do
          it_behaves_like 'authorizing granular token permissions for GraphQL', :apply_security_scan_profiles do
            let(:user) { current_user }
            let(:boundary_object) { project1 }
            let(:project_ids) { [project1.to_global_id.to_s] }
            let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
          end
        end

        context 'when every target is a group' do
          it_behaves_like 'authorizing granular token permissions for GraphQL', :apply_security_scan_profiles do
            let(:user) { current_user }
            let(:boundary_object) { root_group }
            let(:project_ids) { nil }
            let(:group_ids) { [group1.to_global_id.to_s] }
            let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
          end
        end

        context 'when the token covers only one of the projects' do
          let(:pat) do
            create(:granular_pat, user: current_user, boundary: ::Authz::Boundary.for(project1),
              permissions: ::Authz::PermissionGroups::Assignable
                .preferred_for_permission(:apply_security_scan_profiles).name)
          end

          before do
            create(:security_scan_profile_project, scan_profile: profile, project: project1)
          end

          it 'returns an access error and detaches nothing', :aggregate_failures do
            expect { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }
              .not_to change { Security::ScanProfileProject.count }

            expect_graphql_errors_to_include(/requires a fine-grained personal access token/)
          end
        end
      end

      it 'triggers an internal event' do
        expect { post_graphql_mutation(mutation, current_user: current_user) }
          .to trigger_internal_events('detach_scan_profile').with(
            category: 'Mutations::Security::ScanProfiles::Detach',
            user: current_user,
            namespace: root_group
          )
      end

      context 'with persisted profile id' do
        before do
          create(:security_scan_profile_project, scan_profile: profile, project: project1)
          create(:security_scan_profile_project, scan_profile: profile, project: project2)
        end

        it 'detaches the profile from projects' do
          expect { post_graphql_mutation(mutation, current_user: current_user) }
            .to change { Security::ScanProfileProject.count }.by(-2)

          expect(response).to have_gitlab_http_status(:success)
          expect(mutation_result['errors']).to be_empty
          expect(Security::ScanProfileProject.by_project_id(project1).for_scan_profiles(profile)).not_to exist
          expect(Security::ScanProfileProject.by_project_id(project2).for_scan_profiles(profile)).not_to exist
        end
      end

      context 'with template based profile id (preset key)' do
        let(:security_scan_profile_id) { 'gid://gitlab/Security::ScanProfile/triage_and_remediation_standard' }

        def create_saved_preset(preset_key)
          create(:security_scan_profile,
            namespace: root_group,
            scan_type: :triage_and_remediation,
            name: Security::DefaultScanProfiles.find_by_preset_key(preset_key).name,
            gitlab_recommended: true)
        end

        context 'when the template was never applied' do
          it 'returns no errors and changes nothing' do
            create(:security_scan_profile_project, scan_profile: profile, project: project1)

            expect { post_graphql_mutation(mutation, current_user: current_user) }
              .to not_change { Security::ScanProfile.count }
              .and not_change { Security::ScanProfileProject.count }
              .and not_trigger_internal_events('detach_scan_profile')

            expect(response).to have_gitlab_http_status(:success)
            expect(mutation_result['errors']).to be_empty
          end
        end

        context 'when only another preset of the same scan type is saved' do
          let!(:conservative) { create_saved_preset(:triage_and_remediation_conservative) }

          before do
            create(:security_scan_profile_project, scan_profile: conservative, project: project1)
          end

          it 'changes nothing and keeps the other preset attached' do
            expect { post_graphql_mutation(mutation, current_user: current_user) }
              .not_to change { Security::ScanProfileProject.count }

            expect(mutation_result['errors']).to be_empty
            expect(Security::ScanProfileProject.by_project_id(project1).for_scan_profiles(conservative)).to exist
          end
        end

        context 'when the template has a saved preset' do
          let!(:standard) { create_saved_preset(:triage_and_remediation_standard) }

          before do
            create(:security_scan_profile_project, scan_profile: standard, project: project1)
            create(:security_scan_profile_project, scan_profile: profile, project: project1)
          end

          it 'detaches the saved preset' do
            expect { post_graphql_mutation(mutation, current_user: current_user) }
              .to change { Security::ScanProfileProject.count }.by(-1)

            expect(mutation_result['errors']).to be_empty
            expect(Security::ScanProfileProject.by_project_id(project1).for_scan_profiles(standard)).not_to exist
            expect(Security::ScanProfileProject.by_project_id(project1).for_scan_profiles(profile)).to exist
          end
        end
      end

      context 'with a scan type that has no preset template' do
        let(:security_scan_profile_id) { 'gid://gitlab/Security::ScanProfile/container_scanning' }

        it_behaves_like 'a mutation that returns a top-level access error'
      end

      context 'with unknown preset key' do
        let(:security_scan_profile_id) { 'gid://gitlab/Security::ScanProfile/invalid_type' }

        it_behaves_like 'a mutation that returns a top-level access error'
      end

      context 'with groups in items' do
        let(:project_ids) { nil }
        let(:group_ids) { [group1.to_global_id.to_s] }

        it 'enqueues worker for groups' do
          expect(Security::ScanProfiles::DetachWorker)
            .to receive(:bulk_perform_async).with(
              contain_exactly([group1.id, profile.id, current_user.id, a_kind_of(String), true])
            )

          post_graphql_mutation(mutation, current_user: current_user)

          expect(response).to have_gitlab_http_status(:success)
          expect(mutation_result['errors']).to be_empty
        end

        it 'does not delete project associations directly' do
          create(:security_scan_profile_project, scan_profile: profile, project: project1)

          expect { post_graphql_mutation(mutation, current_user: current_user) }
            .not_to change { Security::ScanProfileProject.count }
        end
      end

      context 'with mixed groups and projects' do
        let(:project_ids) { [project1.to_global_id.to_s] }
        let(:group_ids) { [group1.to_global_id.to_s] }

        before do
          create(:security_scan_profile_project, scan_profile: profile, project: project1)
        end

        it 'detaches from projects and enqueues workers for groups' do
          expect(Security::ScanProfiles::DetachWorker)
            .to receive(:bulk_perform_async).with(
              contain_exactly([group1.id, profile.id, current_user.id, a_kind_of(String), true])
            )

          expect { post_graphql_mutation(mutation, current_user: current_user) }
            .to change { Security::ScanProfileProject.count }.by(-1)

          expect(response).to have_gitlab_http_status(:success)
        end
      end

      context 'when validating arguments' do
        context 'when no project_ids or group_ids provided' do
          let(:project_ids) { nil }
          let(:group_ids) { nil }

          it 'returns GraphQL error' do
            post_graphql_mutation(mutation, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors.first['message']).to eq('All items should belong to the same root group')
          end
        end

        context 'when too many IDs provided' do
          let(:maximum_number_of_ids) { Mutations::Security::ScanProfiles::Detach::MAX_IDS }
          let(:project_ids) do
            Array.new(maximum_number_of_ids + 1) { project1.to_global_id.to_s }
          end

          it 'returns validation error' do
            post_graphql_mutation(mutation, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors.first['message'])
              .to eq("Too many ids (maximum: #{maximum_number_of_ids})")
          end
        end

        context 'when items are from different root namespaces' do
          let_it_be(:other_project) { create(:project, namespace: another_root_group) }
          let(:project_ids) { [project1.to_global_id.to_s, other_project.to_global_id.to_s] }

          before_all do
            another_root_group.add_maintainer(current_user)
          end

          it 'returns validation error' do
            post_graphql_mutation(mutation, current_user: current_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors.first['message']).to eq('All items should belong to the same root group')
          end
        end

        context 'when project is in a personal namespace' do
          let_it_be(:personal_namespace_user) { create(:user, :with_namespace) }
          let_it_be(:personal_project) { create(:project, namespace: personal_namespace_user.namespace) }
          let(:project_ids) { [personal_project.to_global_id.to_s] }

          it 'returns validation error instead of an internal server error' do
            post_graphql_mutation(mutation, current_user: personal_namespace_user)

            expect(response).to have_gitlab_http_status(:success)
            expect(graphql_errors.first['message']).to eq('All items should belong to the same root group')
          end
        end
      end

      context 'when profile does not exist' do
        let(:security_scan_profile_id) { "gid://gitlab/Security::ScanProfile/#{non_existing_record_id}" }

        it_behaves_like 'a mutation that returns a top-level access error'
      end

      context 'when profile is from different root namespace' do
        let_it_be(:other_profile) do
          create(:security_scan_profile,
            namespace: another_root_group,
            scan_type: :secret_detection)
        end

        let(:security_scan_profile_id) { other_profile.to_global_id.to_s }

        it_behaves_like 'a mutation that returns a top-level access error'
      end

      context 'when user lacks permission for some projects' do
        let(:project_ids) { [project1.to_global_id.to_s, project2.to_global_id.to_s] }

        before do
          create(:security_scan_profile_project, scan_profile: profile, project: project1)
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?)
            .with(current_user, :apply_security_scan_profiles, project2).and_return(false)
        end

        it_behaves_like 'a mutation that returns a top-level access error'

        it 'does not detach from any projects' do
          expect { post_graphql_mutation(mutation, current_user: current_user) }
            .not_to change { Security::ScanProfileProject.count }
        end
      end

      context 'when user lacks permission for some groups' do
        let(:group_ids) { [root_group.to_global_id.to_s, subgroup.to_global_id.to_s] }

        before do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?)
            .with(current_user, :apply_security_scan_profiles, subgroup).and_return(false)
        end

        it_behaves_like 'a mutation that returns a top-level access error'
      end

      context 'when using subgroup project' do
        let(:project_ids) { [subgroup_project.to_global_id.to_s] }

        before do
          create(:security_scan_profile_project, scan_profile: profile, project: subgroup_project)
        end

        it 'detaches successfully' do
          expect { post_graphql_mutation(mutation, current_user: current_user) }
            .to change { Security::ScanProfileProject.count }.by(-1)

          expect(response).to have_gitlab_http_status(:success)
          expect(mutation_result['errors']).to be_empty
        end
      end

      context 'when profile is not attached to some projects' do
        before do
          create(:security_scan_profile_project, scan_profile: profile, project: project1)
        end

        it 'is idempotent and detaches only attached projects' do
          expect { post_graphql_mutation(mutation, current_user: current_user) }
            .to change { Security::ScanProfileProject.count }.by(-1)

          expect(response).to have_gitlab_http_status(:success)
          expect(mutation_result['errors']).to be_empty
        end
      end

      context 'when profile is not attached to any of the projects' do
        it 'succeeds without errors' do
          expect { post_graphql_mutation(mutation, current_user: current_user) }
            .not_to change { Security::ScanProfileProject.count }

          expect(response).to have_gitlab_http_status(:success)
          expect(mutation_result['errors']).to be_empty
        end
      end
    end
  end
end
