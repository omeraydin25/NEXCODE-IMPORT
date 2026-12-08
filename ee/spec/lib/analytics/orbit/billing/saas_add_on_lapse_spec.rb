# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Orbit GitLab.com add-on lapse', :saas_gitlab_com_subscriptions, feature_category: :knowledge_graph do
  let_it_be_with_reload(:group) { create(:group) }

  before do
    stub_licensed_features(orbit: true)

    create(:orbit_namespace_enrollment, namespace: group, source: :direct)
    create(:knowledge_graph_enabled_namespace, namespace: group)
    create(:gitlab_subscription_add_on_purchase, :orbit_promo, :expired, namespace: group)
  end

  it 'stops queries' do
    expect(::Analytics::KnowledgeGraph::OrbitLicense.entitled?(group)).to be(false)
  end

  it 'stops indexing after the ended-trials cron runs', :sidekiq_inline do
    ::Analytics::Orbit::ScheduleDisableEndedTrialsWorker.new.perform

    expect(group.reload.knowledge_graph_enabled_namespace).to be_nil
  end
end
