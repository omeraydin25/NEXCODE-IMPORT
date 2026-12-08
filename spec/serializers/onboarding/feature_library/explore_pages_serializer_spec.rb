# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Onboarding::FeatureLibrary::ExplorePagesSerializer, feature_category: :onboarding do
  using RSpec::Parameterized::TableSyntax

  let(:user) { build_stubbed(:user) }
  let(:group) { build_stubbed(:group) }
  let(:catalog) { Onboarding::FeatureLibrary::Catalog }
  let(:base_plan) { :free }
  let(:deployment) { :saas }
  let(:edition) { :ee }
  # A real context with stubbed plan data, so includes_tier? compares against base_plan.
  let(:plan_context) do
    Onboarding::FeatureLibrary::CurrentPlanContext.new(resource: group).tap do |context|
      allow(context).to receive_messages(
        to_h: { deployment: deployment, current_plan: base_plan, base_plan: base_plan, trial: false },
        edition: edition,
        tier_pages: Onboarding::FeatureLibrary::CurrentPlanContext::PLANS.drop(
          Onboarding::FeatureLibrary::CurrentPlanContext::PLANS.index(base_plan) + 1
        ),
        base_plan: base_plan,
        deployment: deployment
      )
    end
  end

  let(:cta) { { type: 'upgrade', text: 'Upgrade', url: 'https://example.com' } }
  let(:premium_item) { nav_item }
  let(:ultimate_item) { nav_item(item_id: :security_dashboard, tier: :ultimate, docs_path: 'user/x.md#reports') }
  let(:add_on_item) { nav_item(item_id: :ai_agents, category: :duo_agents_menu, tier: :add_on) }
  let(:enhanced_item) do
    nav_item(item_id: :labels, category: :manage_menu, tier: :free, licensed_features: [],
      enhancements: { premium: 'Scoped labels', ultimate: 'Custom fields' })
  end

  let(:premium_only_enhanced_item) do
    nav_item(item_id: :milestones, category: :plan_menu, tier: :free, licensed_features: [],
      enhancements: { premium: 'Burndown charts' })
  end

  let(:premium_highlight) { capability }
  let(:ultimate_highlight) { capability(id: :advanced_sast, tier: :ultimate) }
  let(:credits) { capability(id: :duo_agent_platform, tier: :add_on) }
  let(:compute_minutes) do
    capability(id: :compute_minutes_premium, title: 'Compute minutes',
      description: 'Get %{plan_minutes} a month, up from %{base_minutes} on %{base_plan}')
  end

  def nav_item(**attributes)
    catalog::NavItem.new(
      item_id: :audit_events, panel: :group, category: :secure_menu, tier: :premium,
      licensed_features: [:audit_events], title: 'Audit events', description: 'Track changes',
      icon: 'audit-events', docs_path: 'user/compliance/audit_events.md', **attributes
    )
  end

  def capability(**attributes)
    catalog::Capability.new(
      id: :merge_controls, panel: :group, tier: :premium, title: 'Merge controls',
      description: 'Require approvals', icon: 'code', docs_path: 'ci/pipelines/merge_trains.md', **attributes
    )
  end

  subject(:result) { described_class.new(user: user, resource: group, panel: 'group').as_json }

  before do
    stub_feature_flags(feature_catalog_registration_features_page: false)
    allow(Onboarding::FeatureLibrary::CurrentPlanContext).to receive(:new).with(resource: group)
      .and_return(plan_context)
    allow(Onboarding::FeatureLibrary::UpgradeCta).to receive(:new)
      .and_return(instance_double(Onboarding::FeatureLibrary::UpgradeCta, build: cta))
    allow(catalog).to receive_messages(
      nav_items: [premium_item, ultimate_item, add_on_item, enhanced_item, premium_only_enhanced_item],
      capabilities: [premium_highlight, ultimate_highlight, credits, compute_minutes]
    )
  end

  def page(plan)
    result[:pages].find { |entry| entry[:plan] == plan }
  end

  def item_ids(plan)
    page(plan)[:categories].flat_map { |category| category[:items].map { |item| [item[:id], item[:label][:type]] } }
  end

  it 'has compute minutes for every plan' do
    expect(described_class::COMPUTE_MINUTES.keys).to eq(Onboarding::FeatureLibrary::CurrentPlanContext::PLANS)
  end

  it 'returns the plan context and one page per upgrade tier', :aggregate_failures do
    expect(result[:current_plan_context]).to eq(plan_context.to_h)
    expect(result[:pages].map { |entry| entry[:plan] }).to eq(%i[premium ultimate])
  end

  it 'attaches the page CTA built for the page plan and base plan' do
    expect(page(:ultimate)[:cta]).to eq(cta)
    expect(Onboarding::FeatureLibrary::UpgradeCta)
      .to have_received(:new).with(user: user, resource: group, plan: :ultimate, base_plan: :free)
  end

  it 'serializes highlights and credits as capability items', :aggregate_failures do
    expect(page(:premium)[:highlights].map { |item| item[:id] }).to eq(%i[merge_controls compute_minutes_premium])
    expect(page(:premium)[:credits]).to contain_exactly(
      a_hash_including(
        id: :duo_agent_platform, source: 'capability', label: a_hash_including(type: 'add_on', plan: :premium)
      )
    )
    expect(page(:premium)[:highlights].first).to include(
      source: 'capability', title: 'Merge controls', description: 'Require approvals', icon: 'code',
      docs_url: '/help/ci/pipelines/merge_trains.md'
    )
  end

  it 'leaves the label off highlights, whose heading already names the plan' do
    expect(page(:premium)[:highlights]).to all(exclude(:label))
  end

  it 'fills the compute minutes copy from the page plan and base plan' do
    expect(page(:premium)[:highlights].last[:description]).to eq('Get 10,000 a month, up from 400 on Free')
  end

  it 'groups nav items by category in sidebar order with translated titles', :aggregate_failures do
    categories = page(:ultimate)[:categories]

    expect(categories.map { |category| category[:id] }).to eq(%i[manage_menu plan_menu duo_agents_menu secure_menu])
    expect(categories.map { |category| category[:title] }).to eq(%w[Manage Plan AI Secure])
    expect(categories.flat_map { |category| category[:items] }.map(&:keys))
      .to all(contain_exactly(:id, :source, :title, :description, :icon, :docs_url, :label))
  end

  it 'labels new, enhanced and add-on items with the page plan', :aggregate_failures do
    expect(item_ids(:premium)).to contain_exactly(
      [:audit_events, 'new'], [:ai_agents, 'add_on'], [:labels, 'enhanced'], [:milestones, 'enhanced']
    )
    expect(page(:premium)[:categories].flat_map { |category| category[:items] }.map { |item| item[:label][:plan] })
      .to all(eq(:premium))
  end

  it 'uses the enhancement text as the description of an enhanced item' do
    labels = page(:ultimate)[:categories].flat_map { |category| category[:items] }.find { |item| item[:id] == :labels }

    expect(labels).to include(
      source: 'nav_item', description: 'Custom fields', label: a_hash_including(type: 'enhanced', plan: :ultimate)
    )
  end

  it 'builds docs URLs with help_page_path, keeping anchors', :aggregate_failures do
    items = page(:ultimate)[:categories].flat_map { |category| category[:items] }

    expect(items.find { |item| item[:id] == :audit_events }[:docs_url]).to eq('/help/user/compliance/audit_events.md')
    expect(items.find { |item| item[:id] == :security_dashboard }[:docs_url]).to eq('/help/user/x.md#reports')
  end

  context 'when the viewer holds Premium' do
    let(:base_plan) { :premium }

    it 'returns only the Ultimate page' do
      expect(result[:pages].map { |entry| entry[:plan] }).to eq([:ultimate])
    end

    it 'drops items and enhancements the plan already includes, but keeps add-ons', :aggregate_failures do
      expect(item_ids(:ultimate)).to contain_exactly(
        [:security_dashboard, 'new'], [:ai_agents, 'add_on'], [:labels, 'enhanced']
      )
    end

    it 'compares compute minutes against Premium' do
      allow(catalog).to receive(:capabilities).and_return([
        ultimate_highlight, capability(id: :compute_minutes_ultimate, tier: :ultimate,
          description: 'Get %{plan_minutes} a month, up from %{base_minutes} on %{base_plan}')
      ])

      expect(page(:ultimate)[:highlights].last[:description]).to eq('Get 50,000 a month, up from 10,000 on Premium')
    end
  end

  context 'when the viewer holds Ultimate' do
    let(:base_plan) { :ultimate }

    it 'returns no pages' do
      expect(result[:pages]).to eq([])
    end
  end

  context 'on self-managed' do
    let(:deployment) { :self_managed }

    it 'reads the catalog for that deployment' do
      expect(catalog).to receive(:explore_pages).with(panel: :group, deployment: :self_managed).and_call_original

      result
    end

    it 'lists the credits with the highlights, without labels, and no credits section', :aggregate_failures do
      expect(page(:premium)[:highlights].map { |item| item[:id] })
        .to eq(%i[merge_controls compute_minutes_premium duo_agent_platform])
      expect(page(:premium)[:highlights]).to all(exclude(:label))
      expect(page(:premium)[:credits]).to eq([])
    end
  end

  describe 'with the catalog content' do
    before do
      allow(catalog).to receive(:nav_items).and_call_original
      allow(catalog).to receive(:capabilities).and_call_original
    end

    where(:panel, :deployment) do
      %w[group project].product(Onboarding::FeatureLibrary::Catalog::DEPLOYMENTS)
    end

    with_them do
      subject(:result) { described_class.new(user: user, resource: group, panel: panel).as_json }

      # A placeholder without a value would raise KeyError here.
      it 'fills every capability description' do
        descriptions = result[:pages].flat_map { |entry| entry[:highlights] + entry[:credits] }.pluck(:description)

        expect(descriptions).to all(be_present.and(exclude('%{')))
      end

      # The modal hides the nav items the sidebar already shows, but never highlights, so this
      # keeps every page from opening empty.
      it 'gives every page a highlight' do
        expect(result[:pages]).to all(include(highlights: be_present))
      end
    end
  end

  describe 'page copy' do
    it 'has page copy for every plan above Free and for the Registration Features page' do
      expect(described_class::PAGE_COPY.keys).to eq(
        Onboarding::FeatureLibrary::CurrentPlanContext::PLANS - [:free] + [catalog::REGISTRATION_FEATURES_PAGE]
      )
    end

    it 'gives each page its title, subtitle and section titles' do
      expect(result[:pages].map { |page| page.slice(:plan, :title, :subtitle, :highlights_title, :credits_title) })
        .to eq([
          {
            plan: :premium,
            title: s_('FeatureLibrary|Explore GitLab Premium'),
            subtitle: s_('FeatureLibrary|Control merges and plan work across teams'),
            highlights_title: s_('FeatureLibrary|Premium highlights'),
            credits_title: s_('FeatureLibrary|Powered by GitLab Credits')
          },
          {
            plan: :ultimate,
            title: s_('FeatureLibrary|Explore GitLab Ultimate'),
            subtitle: s_('FeatureLibrary|All of Premium, plus security, analytics, and more'),
            highlights_title: s_('FeatureLibrary|Ultimate highlights'),
            credits_title: s_('FeatureLibrary|Powered by GitLab Credits')
          }
        ])
    end

    it 'sends no migration notice on EE' do
      expect(result[:pages].pluck(:notice)).to all(be_nil)
    end

    context 'on CE' do
      let(:edition) { :ce }

      it 'gives each page a migration notice that names its plan and links to the CE page' do
        expect(result[:pages].map { |page| page.slice(:plan, :notice) }).to eq([
          {
            plan: :premium,
            notice: {
              text: s_('FeatureLibrary|To use these features, migrate to Enterprise Edition and upgrade ' \
                'to Premium. %{linkStart}Learn more%{linkEnd}'),
              url: 'https://about.gitlab.com/gitlab-community-edition/',
              link_label: s_('FeatureLibrary|Learn more about GitLab Community Edition')
            }
          },
          {
            plan: :ultimate,
            notice: {
              text: s_('FeatureLibrary|To use these features, migrate to Enterprise Edition and upgrade ' \
                'to Ultimate. %{linkStart}Learn more%{linkEnd}'),
              url: 'https://about.gitlab.com/gitlab-community-edition/',
              link_label: s_('FeatureLibrary|Learn more about GitLab Community Edition')
            }
          }
        ])
      end
    end

    it 'adds the label text to each item' do
      items = result[:pages].flat_map do |page|
        page[:credits] + page[:categories].flat_map { |category| category[:items] }
      end

      expect(items.pluck(:label)).to include(
        { type: 'new', plan: :premium, text: s_('FeatureLibrary|New with Premium') },
        { type: 'enhanced', plan: :ultimate, text: s_('FeatureLibrary|Enhanced with Ultimate') },
        { type: 'add_on', plan: :premium, text: s_('FeatureLibrary|Add-on') }
      )
    end
  end

  describe 'the Registration Features page' do
    let(:registration_page) { page(catalog::REGISTRATION_FEATURES_PAGE) }
    let(:group_wiki) do
      nav_item(item_id: :group_wiki, category: :plan_menu, licensed_features: [:group_wikis], title: 'Wiki',
        description: 'Create and manage documentation', icon: 'book', docs_path: 'user/project/wiki/group.md',
        registration_feature: { title: 'Group wikis', description: 'Keep documentation' })
    end

    let(:group_webhooks) do
      capability(id: :group_webhooks, category: :manage_menu, licensed_features: [:group_webhooks],
        title: 'Group webhooks', description: 'Notify other tools', icon: 'settings',
        docs_path: 'user/project/integrations/webhooks.md#group-webhooks')
    end

    let(:deployment) { :self_managed }
    let(:trial) { false }
    let(:service_ping_configurable) { true }
    let(:registration_features_enabled) { false }

    before do
      stub_feature_flags(feature_catalog_registration_features_page: true)
      allow(plan_context).to receive_messages(
        trial?: trial, service_ping_configurable?: service_ping_configurable,
        registration_features_enabled?: registration_features_enabled
      )
      allow(catalog).to receive(:self_managed_registration_features).with(panel: :group)
        .and_return([group_wiki, group_webhooks])
    end

    it 'comes before the tier pages' do
      expect(result[:pages].pluck(:plan)).to eq(%i[registration_features premium ultimate])
    end

    it 'lists every feature under its category, in sidebar order, with no highlights or labels', :aggregate_failures do
      expect(registration_page).to include(highlights: [], credits: [], filters_by_category: true)
      expect(registration_page[:categories].map { |category| category.slice(:id, :title) }).to eq([
        { id: :manage_menu, title: s_('Navigation|Manage') },
        { id: :plan_menu, title: s_('Navigation|Plan') }
      ])
      expect(registration_page[:categories].first[:items]).to contain_exactly(
        {
          id: :group_webhooks, source: 'capability', title: 'Group webhooks', description: 'Notify other tools',
          icon: 'settings', docs_url: '/help/user/project/integrations/webhooks.md#group-webhooks'
        }
      )
    end

    it 'shows a nav item with its card copy, not its sidebar copy' do
      expect(registration_page[:categories].last[:items]).to contain_exactly(
        {
          id: :group_wiki, source: 'nav_item', title: 'Group wikis', description: 'Keep documentation',
          icon: 'book', docs_url: '/help/user/project/wiki/group.md'
        }
      )
    end

    it 'attaches the CTA built for the page' do
      expect(registration_page[:cta]).to eq(cta)
      expect(Onboarding::FeatureLibrary::UpgradeCta)
        .to have_received(:new).with(user: user, resource: group, plan: :registration_features, base_plan: :free)
    end

    it 'gives EE the same entry card and page title, and no notice' do
      expect(registration_page.slice(:entry_title, :title, :subtitle, :notice)).to eq(
        entry_title: s_('FeatureLibrary|Registration Features Program'),
        title: s_('FeatureLibrary|Registration Features Program'),
        subtitle: s_('FeatureLibrary|Use advanced features at no cost'),
        notice: nil
      )
    end

    context 'on CE' do
      let(:edition) { :ce }

      it 'invites the viewer to migrate, with a notice that links to the Registration Features docs' do
        expect(registration_page.slice(:entry_title, :title, :subtitle, :notice)).to eq(
          entry_title: s_('FeatureLibrary|Explore migrating'),
          title: s_('FeatureLibrary|Explore Enterprise Edition features'),
          subtitle: s_('FeatureLibrary|Get more free features on Enterprise Edition'),
          notice: {
            text: s_('FeatureLibrary|To use these features, migrate to Enterprise Edition and turn on ' \
              'Service Ping. %{linkStart}Learn more%{linkEnd}'),
            url: '/help/administration/settings/usage_statistics.md#registration-features-program',
            link_label: s_('FeatureLibrary|Learn more about registration features (opens in a new tab)')
          }
        )
      end
    end

    context 'when the viewer is not offered it' do
      where(:deployment, :base_plan, :trial, :service_ping_configurable, :registration_features_enabled) do
        :saas         | :free    | false | true  | false
        :self_managed | :free    | false | true  | true
        :self_managed | :premium | false | true  | false
        :self_managed | :free    | true  | true  | false
        :self_managed | :free    | false | false | false
      end

      with_them do
        it 'is left out' do
          expect(result[:pages].pluck(:plan)).not_to include(:registration_features)
        end
      end
    end

    context 'when the flag is disabled' do
      before do
        stub_feature_flags(feature_catalog_registration_features_page: false)
      end

      it 'is left out' do
        expect(result[:pages].pluck(:plan)).to eq(%i[premium ultimate])
      end
    end
  end

  # rubocop:disable RSpec/FactoryBot/AvoidCreate -- available? reads persisted records, memberships and organization owners
  describe '.available?' do
    let_it_be(:member) { create(:user) }
    let_it_be(:non_member) { create(:user) }
    let_it_be(:root_group) { create(:group, :public, guests: member) }
    let_it_be(:subgroup) { create(:group, :public, parent: root_group) }

    subject(:available) { described_class.available?(user: viewer, resource: resource) }

    # Undo the file-level stub, which only accepts `group`, so the real plan context decides.
    before do
      allow(Onboarding::FeatureLibrary::CurrentPlanContext).to receive(:new).and_call_original
    end

    where(:viewer, :resource, :expected) do
      ref(:member)     | ref(:root_group) | true
      ref(:non_member) | ref(:root_group) | false
      nil              | ref(:root_group) | false
      ref(:member)     | nil              | false
    end

    with_them do
      it { is_expected.to be(expected) }
    end

    context 'with an unsaved project, as on the New project page' do
      let(:viewer) { member }
      let(:resource) { Project.new }

      it { is_expected.to be(false) }
    end

    context 'with a project in an organization' do
      let_it_be(:organization) { create(:organization) }
      let_it_be(:org_project) do
        group = create(:group, :public, organization: organization)
        create(:project, :public, group: group, organization: organization)
      end

      let(:resource) { org_project }

      context 'when the viewer owns the organization but is not a member' do
        let(:viewer) { create(:organization_owner, organization: organization).user }

        it { is_expected.to be(true) }
      end

      context 'when the viewer owns another organization' do
        let(:viewer) { create(:organization_owner, :without_common_organization).user }

        it { is_expected.to be(false) }
      end
    end

    context 'when the flag is enabled for the root group only' do
      let(:viewer) { member }

      before do
        stub_feature_flags(feature_catalog_explore_pages: root_group)
      end

      context 'with a subgroup' do
        let(:resource) { subgroup }

        it { is_expected.to be(true) }
      end

      context 'with another root group' do
        let(:resource) { create(:group, :public, guests: member) }

        it { is_expected.to be(false) }
      end
    end

    context 'when the flag is disabled' do
      let(:viewer) { member }
      let(:resource) { root_group }

      before do
        stub_feature_flags(feature_catalog_explore_pages: false)
      end

      it { is_expected.to be(false) }
    end

    context 'when the viewer has no plan to upgrade to' do
      let(:viewer) { member }
      let(:resource) { root_group }

      before do
        allow(Onboarding::FeatureLibrary::CurrentPlanContext).to receive(:new).with(resource: root_group)
          .and_return(instance_double(Onboarding::FeatureLibrary::CurrentPlanContext, has_upgrade_pages?: false))
      end

      it { is_expected.to be(false) }
    end
  end
  # rubocop:enable RSpec/FactoryBot/AvoidCreate
end
