# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GroupSamlIdentityFinder, feature_category: :system_access do
  include Gitlab::Routing

  let(:user) { create(:user) }
  let!(:identity) { create(:group_saml_identity, user: user) }
  let(:saml_provider) { identity.saml_provider }
  let(:group) { saml_provider.group }

  subject(:finder) { described_class.new(user: user) }

  describe ".find_by_group_and_uid" do
    it "finds identity matching user and group" do
      expect(described_class.find_by_group_and_uid(group: group, uid: identity.extern_uid)).to eq(identity)
    end

    it "returns nil when no saml_provider exists" do
      group.saml_provider.destroy!

      expect(described_class.find_by_group_and_uid(group: group, uid: identity.extern_uid)).to be_nil
    end
  end

  describe "#find_linked" do
    it "finds identity matching user and group" do
      expect(finder.find_linked(group: group)).to eq(identity)
    end

    it "returns nil when no saml_provider exists" do
      group.saml_provider.destroy!

      expect(finder.find_linked(group: group)).to be_nil
    end

    it "returns nil when group is nil" do
      expect(finder.find_linked(group: nil)).to be_nil
    end
  end

  describe "#all" do
    it "finds Group SAML identities for a user" do
      expect(finder.all.first).to eq(identity)
    end

    it "avoids N+1 on access to provider and group path" do
      identity = finder.all.first

      expect { group_path(identity.saml_provider.group) }.not_to exceed_query_limit(0)
    end
  end
end
