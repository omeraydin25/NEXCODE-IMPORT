# frozen_string_literal: true

require 'rubocop_spec_helper'
require_relative '../../../../../rubocop/cop/gitlab/authz/read_all_resources'

RSpec.describe RuboCop::Cop::Gitlab::Authz::ReadAllResources, feature_category: :permissions do
  let(:msg) do
    'Avoid checking `read_all_resources`. Check a permission for the data being read instead, ' \
      'granted to admins and auditors so neither loses access. ' \
      'See https://gitlab.com/gitlab-org/gitlab/-/work_items/642566.'
  end

  let(:grant_msg) do
    'Only the base policies may enable `read_all_resources`. Grant a permission for the data being read instead. ' \
      'See https://gitlab.com/gitlab-org/gitlab/-/work_items/642566.'
  end

  it 'flags can_read_all_resources?' do
    expect_offense(<<~RUBY)
      user.can_read_all_resources?
           ^^^^^^^^^^^^^^^^^^^^^^^ #{msg}
    RUBY
  end

  it 'flags can_read_all_resources? with safe navigation' do
    expect_offense(<<~RUBY)
      current_user&.can_read_all_resources?
                    ^^^^^^^^^^^^^^^^^^^^^^^ #{msg}
    RUBY
  end

  it 'flags authenticated_with_can_read_all_resources!' do
    expect_offense(<<~RUBY)
      authenticated_with_can_read_all_resources!
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{msg}
    RUBY
  end

  it 'flags Ability.allowed? with read_all_resources' do
    expect_offense(<<~RUBY)
      Ability.allowed?(user, :read_all_resources)
                             ^^^^^^^^^^^^^^^^^^^ #{msg}
    RUBY
  end

  it 'flags can? with read_all_resources in a policy rule' do
    expect_offense(<<~RUBY)
      rule { can?(:read_all_resources) }.enable :read_snippet
                  ^^^^^^^^^^^^^^^^^^^ #{msg}
    RUBY
  end

  it 'flags authorize! with read_all_resources' do
    expect_offense(<<~RUBY)
      authorize! :read_all_resources
                 ^^^^^^^^^^^^^^^^^^^ #{msg}
    RUBY
  end

  it 'flags enabling read_all_resources outside the base policies' do
    expect_offense(<<~RUBY, 'app/policies/project_policy.rb')
      rule { maintainer }.enable :read_all_resources
                                 ^^^^^^^^^^^^^^^^^^^ #{grant_msg}
    RUBY
  end

  it 'does not flag preventing read_all_resources' do
    expect_no_offenses(<<~RUBY, 'app/policies/project_policy.rb')
      rule { blocked }.prevent :read_all_resources
    RUBY
  end

  %w[app/policies/base_policy.rb ee/app/policies/ee/base_policy.rb].each do |path|
    it "does not flag granting read_all_resources in #{path}" do
      expect_no_offenses(<<~RUBY, path)
        rule { admin }.policy do
          enable :read_all_resources
        end
        rule { auditor }.enable :read_all_resources
      RUBY
    end
  end

  it 'does not flag read_all_resources outside a check or grant' do
    expect_no_offenses(<<~RUBY)
      { read_all_resources: true }
      PERMISSIONS = [:read_all_resources].freeze
    RUBY
  end

  it 'does not flag other permissions' do
    expect_no_offenses(<<~RUBY)
      Ability.allowed?(user, :read_runner, runner)
      rule { admin }.enable :read_runner
      user.can_admin_all_resources?
    RUBY
  end
end
