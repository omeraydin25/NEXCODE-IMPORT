# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Onboarding::FeatureLibrary::Catalog, '.self_managed_registration_features', feature_category: :onboarding do
  let(:instance_features) do
    %i[
      send_emails_from_admin_area repository_size_limit maintenance_mode password_complexity
      email_additional_text export_user_permissions devops_adoption instance_level_devops_adoption
    ]
  end

  let(:registration_features) do
    described_class::PANELS.flat_map { |panel| described_class.self_managed_registration_features(panel: panel) }
  end

  let(:listed_features) { registration_features.flat_map(&:licensed_features).uniq }

  it 'only lists features that Registration Features unlock' do
    unknown = listed_features - GitlabSubscriptions::Features::FEATURES_WITH_USAGE_PING

    expect(unknown).to be_empty, "Not registration features: #{unknown.join(', ')} " \
      "(update #{panel_file(:group)} or #{panel_file(:project)})"
  end

  it 'lists every group and project feature that Registration Features unlock' do
    missing = GitlabSubscriptions::Features::FEATURES_WITH_USAGE_PING - instance_features - listed_features

    expect(missing).to be_empty, "Registration features without a catalog entry: #{missing.join(', ')} " \
      "(add them to #{panel_file(:group)} or #{panel_file(:project)}, which explain how, " \
      "or to instance_features if they're instance-wide)"
  end

  it 'only exempts features that Registration Features unlock' do
    expect(instance_features - GitlabSubscriptions::Features::FEATURES_WITH_USAGE_PING).to be_empty
  end

  # @note Read from the plan table, since minimum_plan_for refuses global features such as elastic_search.
  def registration_tier(licensed_features)
    plans = licensed_features.flat_map { |feature| GitlabSubscriptions::Features::PLANS_BY_FEATURE.fetch(feature) }
    plan = plans.min_by { |name| License::EE_ALL_PLANS.index(name) }

    EE::Sidebars::Menu::LEGACY_PLAN_TIERS.fetch(plan, plan.to_sym)
  end

  it 'stores the lowest plan of each feature', :aggregate_failures do
    registration_features.each do |feature|
      tier = registration_tier(feature.licensed_features)

      id = feature.try(:item_id) || feature.id

      expect(feature.tier).to eq(tier), "#{feature.panel}/#{id}: stored tier #{feature.tier.inspect}, " \
        "licensed features #{feature.licensed_features.inspect} are #{tier.inspect}"
    end
  end

  def panel_file(panel)
    "app/models/onboarding/feature_library/catalog/#{panel}_panel.rb"
  end
end
