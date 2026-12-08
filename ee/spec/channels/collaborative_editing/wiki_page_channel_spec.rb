# frozen_string_literal: true

require 'spec_helper'

RSpec.describe CollaborativeEditing::WikiPageChannel, :clean_gitlab_redis_shared_state,
  :with_current_organization, feature_category: :wiki do
  let_it_be(:group) { create(:group) }
  let_it_be(:developer) { create(:user, developer_of: group) }

  before do
    stub_licensed_features(group_wikis: true)
    stub_action_cable_connection current_user: developer, current_organization: current_organization
  end

  [32767, 32768, 32769].each do |size|
    context "with #{size} saved source bytes" do
      let(:page) { create(:wiki_page, container: group, content: 'x' * size) }

      it 'enforces the same initial admission limit for group wikis', :aggregate_failures do
        parameters = { container_full_path: group.full_path, slug: page.slug }
        expect(Gitlab::CollaborativeEditing::DocumentStore).not_to receive(:new) if size > 32768

        subscribe(parameters)

        if size <= 32768
          expect(subscription).to be_confirmed
          expect(subscription.send(:store)).to be_present
        else
          expect(subscription).to be_rejected
          expect(subscription.send(:store)).to be_nil
        end
      end
    end
  end
end
