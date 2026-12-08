# frozen_string_literal: true

require 'rubocop_spec_helper'
require_relative '../../../../rubocop/cop/gitlab/avoid_direct_gitlab_subscription_usage'

RSpec.describe RuboCop::Cop::Gitlab::AvoidDirectGitlabSubscriptionUsage, feature_category: :plan_provisioning do
  shared_examples 'raises rubocop offense' do |code, offending_code = code|
    it "registers offense for #{code}" do
      offset = code.index(offending_code)

      expect_offense(<<~RUBY)
      #{code}
      #{' ' * offset}#{'^' * offending_code.length} Read `actual_gitlab_subscription`, the subscription that applies to the group. [...]
      RUBY
    end
  end

  context 'when reading the association' do
    it_behaves_like 'raises rubocop offense', 'namespace.gitlab_subscription'
    it_behaves_like 'raises rubocop offense', 'namespace&.gitlab_subscription'
    it_behaves_like 'raises rubocop offense', 'group.root_ancestor.gitlab_subscription.trial?',
      'group.root_ancestor.gitlab_subscription'
    it_behaves_like 'raises rubocop offense', 'gitlab_subscription&.trial?', 'gitlab_subscription'
  end

  context 'when delegating to the association' do
    it_behaves_like 'raises rubocop offense', 'delegate :trial_ends_on, to: :gitlab_subscription, allow_nil: true'
  end

  context 'when joining the association' do
    it_behaves_like 'raises rubocop offense', 'Namespace.joins(:gitlab_subscription)', ':gitlab_subscription'
    it_behaves_like 'raises rubocop offense', 'Namespace.left_joins(:gitlab_subscription)', ':gitlab_subscription'
    it_behaves_like 'raises rubocop offense', 'Project.joins(namespace: :gitlab_subscription)', ':gitlab_subscription'
  end

  context 'when a hash condition names the table' do
    it_behaves_like 'raises rubocop offense', 'Namespace.where(gitlab_subscriptions: { trial: true })',
      'gitlab_subscriptions'
    it_behaves_like 'raises rubocop offense', 'Namespace.where.not(gitlab_subscriptions: { trial: true })',
      'gitlab_subscriptions'
    it_behaves_like 'raises rubocop offense',
      'Plan.where(name: names, gitlab_subscriptions: { namespace_id: namespace })', 'gitlab_subscriptions'
  end

  context 'when a joins or where string names the table' do
    it_behaves_like 'raises rubocop offense',
      "Namespace.joins('LEFT JOIN gitlab_subscriptions ON gitlab_subscriptions.namespace_id = namespaces.id')",
      "'LEFT JOIN gitlab_subscriptions ON gitlab_subscriptions.namespace_id = namespaces.id'"
    it_behaves_like 'raises rubocop offense', "Namespace.where('gitlab_subscriptions.trial = ?', true)",
      "'gitlab_subscriptions.trial = ?'"
    # rubocop:disable Lint/InterpolationCheck -- the interpolation is part of the source under test
    it_behaves_like 'raises rubocop offense',
      'Namespace.joins("LEFT JOIN gitlab_subscriptions ON gitlab_subscriptions.namespace_id = #{column}")',
      'LEFT JOIN gitlab_subscriptions ON gitlab_subscriptions.namespace_id = '
    # rubocop:enable Lint/InterpolationCheck
  end

  it 'does not register an offense for the reader' do
    expect_no_offenses(<<~RUBY)
      namespace.actual_gitlab_subscription
    RUBY
  end

  it 'does not register an offense for the Organization subscription' do
    expect_no_offenses(<<~RUBY)
      organization.gitlab_subscription
      group.organization.gitlab_subscription
      user&.organization&.gitlab_subscription
      billed_organization.gitlab_subscription
      @organization.gitlab_subscription
    RUBY
  end

  it 'does not register an offense for writes through the association' do
    expect_no_offenses(<<~RUBY)
      namespace.create_gitlab_subscription(plan_code: 'free', seats: 0)
      namespace.build_gitlab_subscription
      namespace.gitlab_subscription = subscription
      namespace.update!(gitlab_subscription_attributes: params)
    RUBY
  end

  it 'does not register an offense for a preload' do
    expect_no_offenses(<<~RUBY)
      namespaces.includes(:route, :gitlab_subscription)
      Project.preload(namespace: :gitlab_subscription)
      Namespace.eager_load(gitlab_subscription: :hosted_plan)
    RUBY
  end

  it 'does not register an offense for other associations or conditions' do
    expect_no_offenses(<<~RUBY)
      Namespace.joins(:route)
      Namespace.includes(:gitlab_subscription_histories)
      Namespace.where(gitlab_subscription_histories: { trial: true })
      Namespace.where(gitlab_subscriptions: true)
      Namespace.select('gitlab_subscriptions.namespace_id')
      Namespace.where(name: 'gitlab_subscriptions')
      Namespace.where('namespaces.name = ?', 'gitlab_subscriptions')
      delegate :name, to: :owner
    RUBY
  end
end
