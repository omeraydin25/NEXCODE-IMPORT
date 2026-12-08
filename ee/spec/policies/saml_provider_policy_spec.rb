# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SamlProviderPolicy, feature_category: :system_access do
  let_it_be(:public_group) { create(:group, :public) }
  let_it_be_with_reload(:private_group) { create(:group, :private) }

  let(:group) { private_group }
  let(:saml_provider) { create(:saml_provider, group: group) }

  subject(:policy) { described_class.new(actor, saml_provider) }

  specify { expect(described_class).to delegate_to(GroupPolicy) }

  context 'when the group is public' do
    let(:group) { public_group }
    let(:actor) { nil }

    it { expect_allowed(:sign_in_with_saml_provider) }
  end

  context 'when the user is signed in' do
    let(:actor) { create(:user) }

    it { expect_allowed(:sign_in_with_saml_provider) }
  end

  context 'with a valid discovery token' do
    let(:actor) { Gitlab::Auth::GroupSaml::TokenActor.new(group.saml_discovery_token) }

    it { expect_allowed(:sign_in_with_saml_provider) }
  end

  context 'with an invalid discovery token' do
    let(:actor) { Gitlab::Auth::GroupSaml::TokenActor.new('xyz') }

    it { expect_disallowed(:sign_in_with_saml_provider) }
  end

  context 'without a user or token' do
    let(:actor) { nil }

    it { expect_disallowed(:sign_in_with_saml_provider) }
  end
end
