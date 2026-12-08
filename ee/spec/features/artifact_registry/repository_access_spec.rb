# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Organization Artifact Registry repository access', :js, :with_current_organization,
  feature_category: :artifact_registry do
  include_context 'with a signed-in organization member and an active Artifact Registry'
  include_context 'with a repository the Artifact Registry client returns'

  let(:name) { 'maven-releases' }
  let(:format) { 'maven' }
  let(:repository_path) { "#{repositories_base_path}/#{name}" }

  let(:repository_attributes) do
    default_repository_attributes.merge('artifacts_count' => 0, 'downloads_count' => 0, 'size_bytes' => 0)
  end

  let(:role_assignments) { [] }

  let(:current_user_access) { { retains_access: false, remains_admin: false, can_read_inherited_roles: false } }
  let(:inherited_roles) { {} }

  before do
    stub_feature_flags(artifact_registry_repository_role_management_ui: current_organization)

    allow(::ArtifactRegistry::Client).to receive(:new).with(current_user: user).and_return(client)
    allow(client).to receive_messages(verify_repositories: [], packages: ::ArtifactRegistry::Page.new(nodes: []))
    allow(client).to receive(:repository_statistics)
      .with(slug: slug, repository_name: name, format: 'maven')
      .and_return(::ArtifactRegistry::RepositoryStatistics.new('packages_count' => 0))
    allow_next_instance_of(::ArtifactRegistry::LookupRoleAssignmentsService) do |service|
      allow(service).to receive(:execute)
        .and_return(ServiceResponse.success(payload: { role_assignments: role_assignments, next_page_token: '' }))
    end
    allow_next_instance_of(::ArtifactRegistry::CurrentUserAccessService) do |service|
      allow(service).to receive(:execute).and_return(ServiceResponse.success(payload: current_user_access))
    end
    allow_next_instance_of(::ArtifactRegistry::LookupInheritedRolesService) do |service|
      allow(service).to receive(:execute)
        .and_return(ServiceResponse.success(payload: { inherited_roles: inherited_roles }))
    end

    visit repository_path
  end

  def open_access_panel
    within_testid('repositories-shell') do
      click_button("More actions for #{name}")

      within_testid('disclosure-content') do
        click_button('Manage access')
      end
    end
  end

  it 'opens a region named by its title that holds the Organization access note', :aggregate_failures do
    open_access_panel

    panel = find('[role="region"][data-testid="access-side-panel"]')
    heading = find_by_testid('access-heading')

    expect(heading).to have_text("Access for #{name}")
    expect(heading['id']).to be_present
    expect(panel['aria-labelledby']).to eq(heading['id'])

    within(panel) do
      expect(page).to have_text('Members with a role in Organization access also have access to this repository.')
    end
  end

  it 'passes axe automated accessibility testing' do
    open_access_panel

    expect(page).to have_testid('access-side-panel')
    expect(page).to be_axe_clean.within_testid('access-side-panel')
  end

  it 'opens the Add members modal that passes axe automated accessibility testing' do
    open_access_panel

    within_testid('access-side-panel') do
      click_button('Add members')
    end

    expect(page).to have_css('[role="dialog"] h2', text: 'Add members')
    expect(page).to have_text("You're adding members to the #{name} repository.")
    expect(page).to be_axe_clean.within('[role="dialog"]')
  end

  context 'with direct members' do
    let!(:member) { create(:user, name: 'Vic Viewer', organizations: [current_organization]) }

    let(:role_assignments) do
      [
        role_assignment(user, :artifact_admin),
        role_assignment(member, :artifact_viewer)
      ]
    end

    def expect_roles(direct, inherited)
      expect(page).to have_css('[data-testid="direct-role"]', exact_text: direct)
      expect(page).to have_css('[data-testid="inherited-role"]', text: inherited)
    end

    def role_assignment(assignee, role)
      ::Gitlab::Iam::Relationships::V1::Relationship.new(
        subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
          identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: assignee.id.to_s)
        ),
        object: ::Gitlab::Iam::Relationships::V1::Object.new(id: repository_attributes['id']),
        kind: :KIND_ASSIGNMENT,
        role: ::Gitlab::Iam::Relationships::V1::Role.new(id: ::ArtifactRegistry::Roles.uuid_for(role))
      )
    end

    it 'opens the Remove member modal that passes axe automated accessibility testing' do
      open_access_panel

      within_testid('access-side-panel') do
        click_button("More actions for #{member.name}")
        click_button('Remove member')
      end

      expect(page).to have_css('[role="dialog"] h2', text: 'Remove member')
      expect(page).to have_text("Are you sure you want to remove #{member.name} from #{name}?")
      expect(page).to be_axe_clean.within('[role="dialog"]')
    end

    it 'opens the Leave repository modal that passes axe automated accessibility testing and returns focus',
      :aggregate_failures do
      open_access_panel

      within_testid('access-side-panel') do
        click_button("More actions for #{user.name}")
        click_button('Leave repository')
      end

      expect(page).to have_css('[role="dialog"] h2', text: 'Leave repository')
      expect(page).to have_text("Are you sure you want to leave #{name}?")
      expect(page).to be_axe_clean.within('[role="dialog"]')

      within('[role="dialog"]') { click_button('Cancel') }

      expect(page).to have_button("More actions for #{user.name}", focused: true)
    end

    it 'leaves the repository for the repositories list, which announces it in a live region',
      :aggregate_failures do
      expect_next_instance_of(
        ::ArtifactRegistry::RevokeRoleAssignmentsService,
        hash_including(revocations: [{ assignee: user, resource_id: repository_attributes['id'] }])
      ) do |service|
        expect(service).to receive(:execute).and_return(ServiceResponse.success)
      end
      allow(client).to receive_messages(
        repositories: ::ArtifactRegistry::Page.new(nodes: []),
        namespace_details: ::ArtifactRegistry::NamespaceDetails.new({ 'slug' => slug }),
        namespace_statistics: ::ArtifactRegistry::NamespaceStatistics.new(
          'repositories_count' => 0, 'deduplicated_size_bytes' => 0
        )
      )

      open_access_panel

      within_testid('access-side-panel') do
        click_button("More actions for #{user.name}")
        click_button('Leave repository')
      end

      within('[role="dialog"]') { click_button('Leave') }

      expect(page).to have_current_path(repositories_base_path, ignore_query: true)
      expect(page).to have_css(
        '[role="status"][aria-live="polite"]',
        text: %(You left the "#{name}" repository. Changes might not take effect right away.)
      )
    end

    it 'opens the Edit access modal that passes axe automated accessibility testing' do
      open_access_panel

      within_testid('access-side-panel') do
        click_button("Edit access for #{member.name}")
      end

      expect(page).to have_css('[role="dialog"] h2', text: "Edit access for #{member.name}")
      expect(page).to have_text('This member may also have a role at the organization level.')

      within('[role="dialog"]') do
        click_button('Expand')
      end

      expect(page).to have_text('View the list of artifacts in this repository')
      expect(page).to be_axe_clean.within('[role="dialog"]')
    end

    context 'when the viewer has an inherited role' do
      let(:current_user_access) { { retains_access: true, remains_admin: false, can_read_inherited_roles: false } }
      let(:inherited_roles) { { user.id.to_s => :artifact_viewer } }

      it 'opens the own Edit access modal with its inherited row that passes axe automated accessibility testing',
        :aggregate_failures do
        open_access_panel

        within_testid('access-side-panel') do
          expect_roles('Artifact Admin', 'Artifact Viewer')
          expect(page).to have_text('Inherited')

          click_button("Edit access for #{user.name}")
        end

        expect(page).to have_css('[role="dialog"] h2', text: "Edit access for #{user.name}")

        within('[role="dialog"]') do
          expect(page).to have_text('Inherited from')
          expect(page).to have_text('Organization access')
          expect(page).to have_text('Artifact Viewer')
          expect(page).to have_no_text('This member may also have a role at the organization level.')
        end

        expect(page).to be_axe_clean.within('[role="dialog"]')
      end

      it 'opens the Leave repository modal that names the inherited role and passes axe automated accessibility ' \
        'testing', :aggregate_failures do
        open_access_panel

        within_testid('access-side-panel') do
          expect_roles('Artifact Admin', 'Artifact Viewer')

          click_button("More actions for #{user.name}")
          click_button('Leave repository')
        end

        expect(page).to have_css('[role="dialog"] h2', text: 'Leave repository')
        expect(page).to have_text("You'll still have access with your inherited Artifact Viewer role.")
        expect(page).to be_axe_clean.within('[role="dialog"]')
      end
    end

    context 'when another member has an inherited role' do
      let(:inherited_roles) { { member.id.to_s => :artifact_manager } }

      it "shows the member's inherited role after the direct role and passes axe automated accessibility testing",
        :aggregate_failures do
        open_access_panel

        within_testid('access-side-panel') do
          expect_roles('Artifact Viewer', 'Artifact Manager')
          expect(page).to have_css('[data-testid="inherited-badge"]', count: 1)
        end

        expect(page).to be_axe_clean.within_testid('access-side-panel')
      end

      context 'when the viewer can read inherited roles' do
        let(:current_user_access) { { retains_access: true, remains_admin: true, can_read_inherited_roles: true } }

        it "opens the member's Edit access modal with the permission comparison that passes axe automated " \
          'accessibility testing', :aggregate_failures do
          open_access_panel

          within_testid('access-side-panel') do
            click_button("Edit access for #{member.name}")
          end

          expect(page).to have_css('[role="dialog"] h2', text: "Edit access for #{member.name}")

          within('[role="dialog"]') do
            expect(page).to have_text('Inherited from')
            expect(page).to have_testid('role-permission-comparison')
            expect(page).to have_css('th', text: 'Permissions')
            expect(page).to have_text('Manage repository access')
            expect(page).to have_no_text('This member may also have a role at the organization level.')
          end

          expect(page).to be_axe_clean.within('[role="dialog"]')
        end

        it "hides the Remove member modal's organization-level line" do
          open_access_panel

          within_testid('access-side-panel') do
            click_button("More actions for #{member.name}")
            click_button('Remove member')
          end

          expect(page).to have_css('[role="dialog"] h2', text: 'Remove member')
          expect(page).to have_no_text('This member may also have a role at the organization level.')
        end
      end
    end
  end

  it 'takes focus, closes on Escape, and gives focus back to the actions toggle' do
    open_access_panel

    expect(page).to have_css('[data-testid="access-side-panel"]:focus')

    send_keys :escape

    expect(page).to have_no_testid('access-side-panel')
    expect(page).to have_button("More actions for #{name}", focused: true)
  end
end
