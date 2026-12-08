# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ContainerRegistry::Protection::TagRulePolicy, feature_category: :container_registry do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, creator: user) }

  subject { described_class.new(user, rule) }

  context 'for an immutable tag rule' do
    let_it_be(:rule) { build(:container_registry_protection_tag_rule, :immutable, project:) }
    let(:permission) { :delete_container_registry_protection_tag_rule }

    where(:user_role, :allowed) do
      :developer   | false
      :maintainer  | false
      :owner       | true
    end

    with_them do
      before do
        project.send(:"add_#{user_role}", user)
      end

      it { allowed ? expect_allowed(permission) : expect_disallowed(permission) }
    end
  end
end
