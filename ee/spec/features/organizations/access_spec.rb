# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Organization Access', :js, :with_current_organization, feature_category: :organization do
  let_it_be(:user) { create(:user, :organization_owner, organizations: [current_organization]) }

  before do
    sign_in(user)
  end

  describe 'overview' do
    it 'passes axe automated accessibility testing' do
      visit access_organization_path(current_organization)

      expect(page).to have_testid('resource-cell')
      expect(page).to be_axe_clean.within('#content-body')
    end
  end

  describe 'Artifact Registry access' do
    let_it_be(:mapping) { create(:artifact_registry_namespace_mapping, organization: current_organization) }
    let_it_be(:viewers) { create_list(:user, 2, organizations: [current_organization]) }

    let(:registry) do
      ::ArtifactRegistry::NamespaceMapping::Registry.new(
        ar_namespace_id: mapping.ar_namespace_id, slug: 'acme', status: 'active', created_at: '2026-07-01T10:00:00Z'
      )
    end

    let(:iam_client) { instance_double(Authn::IamService::LookupRelationshipsClient) }

    # @note The page reads real role assignments from IAM, so fake IAM at its client boundary.
    def viewer_assignment(member)
      ::Gitlab::Iam::Relationships::V1::Relationship.new(
        subject: ::Gitlab::Iam::Relationships::V1::Subject.new(
          identity: ::Gitlab::Iam::Relationships::V1::Identity.new(local_id: member.id.to_s)
        ),
        object: ::Gitlab::Iam::Relationships::V1::Object.new(id: mapping.ar_namespace_id),
        kind: :KIND_ASSIGNMENT,
        role: ::Gitlab::Iam::Relationships::V1::Role.new(id: ArtifactRegistry::Roles.uuid_for(:artifact_viewer))
      )
    end

    before do
      allow_next_found_instance_of(::ArtifactRegistry::NamespaceMapping) do |found|
        allow(found).to receive(:registry).and_return(registry)
      end

      issuer = instance_double(Authn::TokenExchange::TokenIssuer, token: 'ar-token')
      allow(Authn::TokenExchange::TokenIssuer).to receive(:new).and_return(issuer)
      allow(Authn::IamService::LookupRelationshipsClient).to receive(:new).and_return(iam_client)
      allow(iam_client).to receive_messages(
        lookup: ::Gitlab::Iam::Lookup::V1::LookupRelationshipsResponse.new(
          relationships: viewers.map { |member| viewer_assignment(member) }
        ),
        lookup_resources: ::Gitlab::Iam::Lookup::V1::LookupResourcesResponse.new(relationships: [])
      )

      visit artifact_registry_access_organization_path(current_organization)

      # Waits for the members table, so each scan sees the rendered page.
      find_by_testid('member-avatar-link', match: :first)
    end

    it 'passes axe automated accessibility testing' do
      expect(page).to be_axe_clean.within('#content-body')
    end

    it 'passes axe on the invite members modal and closes it with Escape from the member picker' do
      click_button s_('OrganizationAccess|Invite members')

      expect(page).to have_css('.modal.show')
      expect(page).to be_axe_clean.within('.modal.show')

      find('#organization-access-invite-members-input').click
      search = find('.modal.show .gl-listbox-search-input')
      search.send_keys(:escape)

      expect(page).to have_css('.modal.show')
      expect(page).to have_no_css('.modal.show .gl-listbox-search-input')

      find('#organization-access-invite-members-input').send_keys(:escape)

      expect(page).to have_no_css('.modal.show')
    end

    it 'passes axe on the role details drawer and returns focus when it closes' do
      first('[data-testid="member-role-button"]').click

      expect(page).to have_css('.gl-drawer')
      expect(page.evaluate_script('document.activeElement.id')).to eq('organization-access-role-details-title')
      expect(page).to be_axe_clean.within('.gl-drawer')

      find('.gl-drawer-close-button').click

      expect(page).to have_no_css('.gl-drawer')
      # `:focus` only matches while the browser window has focus, so read the active element.
      expect(page.evaluate_script('document.activeElement.dataset.testid')).to eq('member-role-button')
    end

    it 'passes axe on the remove member modal' do
      within(first('[data-testid="member-actions"]')) do
        click_button
      end
      click_button s_('OrganizationAccess|Remove member')

      expect(page).to have_css('.modal.show')
      expect(page).to be_axe_clean.within('.modal.show')
    end
  end
end
