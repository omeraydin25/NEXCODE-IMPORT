# frozen_string_literal: true

module Onboarding
  module FeatureLibrary
    # Serializes the Feature catalog Explore pages for one viewer: the Registration Features page when it
    # applies, then the pages their plan can still upgrade to, each filtered to what the plan adds,
    # each with its header CTA.
    class ExplorePagesSerializer
      include Gitlab::Routing

      PLAN_NAMES = { free: N_('Free'), premium: N_('Premium'), ultimate: N_('Ultimate') }.freeze

      # Compute minutes included a month on GitLab.com, per plan. Product confirmation is tracked in
      # https://gitlab.com/gitlab-org/gitlab/-/work_items/632721.
      COMPUTE_MINUTES = { free: 400, premium: 10_000, ultimate: 50_000 }.freeze

      PAGE_COPY = {
        premium: {
          title: N_('FeatureLibrary|Explore GitLab Premium'),
          subtitle: N_('FeatureLibrary|Control merges and plan work across teams'),
          highlights_title: N_('FeatureLibrary|Premium highlights'),
          ee_migration_notice: N_('FeatureLibrary|To use these features, migrate to Enterprise Edition and upgrade ' \
            'to Premium. %{linkStart}Learn more%{linkEnd}')
        },
        ultimate: {
          title: N_('FeatureLibrary|Explore GitLab Ultimate'),
          subtitle: N_('FeatureLibrary|All of Premium, plus security, analytics, and more'),
          highlights_title: N_('FeatureLibrary|Ultimate highlights'),
          ee_migration_notice: N_('FeatureLibrary|To use these features, migrate to Enterprise Edition and upgrade ' \
            'to Ultimate. %{linkStart}Learn more%{linkEnd}')
        },
        registration_features: {
          ce: {
            entry_title: N_('FeatureLibrary|Explore migrating'),
            title: N_('FeatureLibrary|Explore Enterprise Edition features'),
            subtitle: N_('FeatureLibrary|Get more free features on Enterprise Edition'),
            ee_migration_notice: N_('FeatureLibrary|To use these features, migrate to Enterprise Edition and ' \
              'turn on Service Ping. %{linkStart}Learn more%{linkEnd}')
          },
          ee: {
            entry_title: N_('FeatureLibrary|Registration Features Program'),
            title: N_('FeatureLibrary|Registration Features Program'),
            subtitle: N_('FeatureLibrary|Use advanced features at no cost')
          }
        }
      }.freeze

      REGISTRATION_FEATURES_LINK_LABEL = N_('FeatureLibrary|Learn more about registration features ' \
        '(opens in a new tab)')

      CREDITS_TITLE = N_('FeatureLibrary|Powered by GitLab Credits')

      LABEL_TEXT = {
        'new' => {
          premium: N_('FeatureLibrary|New with Premium'),
          ultimate: N_('FeatureLibrary|New with Ultimate')
        },
        'enhanced' => {
          premium: N_('FeatureLibrary|Enhanced with Premium'),
          ultimate: N_('FeatureLibrary|Enhanced with Ultimate')
        }
      }.freeze

      ADD_ON_LABEL_TEXT = N_('FeatureLibrary|Add-on')
      EE_MIGRATION_NOTICE_LINK_LABEL = N_('FeatureLibrary|Learn more about GitLab Community Edition')

      def self.registration_features_docs_url
        Gitlab::Routing.url_helpers.help_page_path(
          'administration/settings/usage_statistics.md', anchor: 'registration-features-program'
        )
      end

      def self.available?(user:, resource:)
        return false unless user && resource&.persisted?
        return false unless ::Feature.enabled?(:feature_catalog_explore_pages, resource.root_ancestor)
        return false unless Ability.allowed?(user, :read_feature_catalog_explore_page, resource)

        CurrentPlanContext.new(resource: resource).has_upgrade_pages?
      end

      def initialize(user:, resource:, panel:)
        @user = user
        @resource = resource
        @panel = panel.to_sym
      end

      def as_json(_options = nil)
        {
          current_plan_context: plan_context.to_h,
          pages: [*registration_features_page, *plan_context.tier_pages.map { |plan| page(plan) }]
        }
      end

      private

      attr_reader :user, :resource, :panel

      def plan_context
        @plan_context ||= CurrentPlanContext.new(resource: resource)
      end

      def base_plan
        plan_context.base_plan
      end

      def explore_pages
        @explore_pages ||= Catalog.explore_pages(panel: panel, deployment: plan_context.deployment)
      end

      def page(plan)
        explore_page = explore_pages.fetch(plan)
        values = description_values(plan)
        copy = PAGE_COPY.fetch(plan)

        {
          plan: plan,
          title: s_(copy[:title]),
          subtitle: s_(copy[:subtitle]),
          highlights_title: s_(copy[:highlights_title]),
          credits_title: s_(CREDITS_TITLE),
          notice: ee_migration_notice(copy),
          cta: UpgradeCta.new(user: user, resource: resource, plan: plan, base_plan: base_plan).build,
          # The highlights heading names the plan, so highlight cards carry no label.
          highlights: explore_page.highlights.map { |capability| capability_item(capability, values) },
          credits: explore_page.credits.map do |capability|
            capability_item(capability, values).merge(label: label('add_on', plan))
          end,
          categories: categories(explore_page, plan)
        }
      end

      def ee_migration_notice(copy)
        return unless plan_context.edition == :ce

        {
          text: s_(copy[:ee_migration_notice]),
          url: promo_url(path: '/gitlab-community-edition/'),
          link_label: s_(EE_MIGRATION_NOTICE_LINK_LABEL)
        }
      end

      def registration_features_page
        return [] unless registration_features_page?

        plan = Catalog::REGISTRATION_FEATURES_PAGE
        copy = PAGE_COPY.fetch(plan).fetch(plan_context.edition)

        [{
          plan: plan,
          entry_title: s_(copy[:entry_title]),
          title: s_(copy[:title]),
          subtitle: s_(copy[:subtitle]),
          filters_by_category: true,
          notice: registration_features_notice(copy),
          cta: UpgradeCta.new(user: user, resource: resource, plan: plan, base_plan: base_plan).build,
          highlights: [],
          credits: [],
          categories: registration_features_categories
        }]
      end

      # A trial already unlocks these features. When gitlab.rb turns Service Ping off, admins
      # can't turn Registration Features on from the UI, so the page would be a dead end.
      def registration_features_page?
        ::Feature.enabled?(:feature_catalog_registration_features_page, resource.root_ancestor) &&
          plan_context.deployment == :self_managed &&
          base_plan == :free &&
          !plan_context.trial? &&
          plan_context.service_ping_configurable? &&
          !plan_context.registration_features_enabled?
      end

      def registration_features_notice(copy)
        return unless copy[:ee_migration_notice]

        {
          text: s_(copy[:ee_migration_notice]),
          url: self.class.registration_features_docs_url,
          link_label: s_(REGISTRATION_FEATURES_LINK_LABEL)
        }
      end

      def registration_features_categories
        features_by_category = Catalog.self_managed_registration_features(panel: panel).group_by(&:category)

        Catalog::CATEGORIES.filter_map do |id, title|
          features = features_by_category[id]
          next unless features

          { id: id, title: s_(title), items: features.map { |feature| registration_feature_item(feature) } }
        end
      end

      def registration_feature_item(feature)
        return capability_item(feature, {}) if feature.is_a?(Catalog::Capability)

        {
          id: feature.item_id,
          source: 'nav_item',
          title: s_(feature.registration_feature[:title]),
          description: s_(feature.registration_feature[:description]),
          icon: feature.icon,
          docs_url: docs_url(feature.docs_path)
        }
      end

      # Items the viewer's plan already includes are left out. Add-ons are never included in a plan.
      # Nav items come first in each category, then enhancements, both in catalog order.
      def categories(explore_page, plan)
        new_items = explore_page.new_items.reject { |item| plan_context.includes_tier?(item.tier) }
        enhancements = explore_page.enhanced_items.reject do |enhancement|
          plan_context.includes_tier?(enhancement.tier)
        end

        new_items_by_category = new_items.group_by(&:category)
        enhancements_by_category = enhancements.group_by { |enhancement| enhancement.nav_item.category }

        Catalog::CATEGORIES.filter_map do |id, title|
          items = new_items_by_category.fetch(id, []).map { |item| nav_item(item, plan) } +
            enhancements_by_category.fetch(id, []).map { |enhancement| enhancement_item(enhancement, plan) }
          next if items.empty?

          { id: id, title: s_(title), items: items }
        end
      end

      def nav_item(item, plan)
        {
          id: item.item_id,
          source: 'nav_item',
          title: item.translated_title,
          description: item.translated_description,
          icon: item.icon,
          docs_url: docs_url(item.docs_path),
          label: label(item.tier == :add_on ? 'add_on' : 'new', plan)
        }
      end

      def enhancement_item(enhancement, plan)
        nav_item(enhancement.nav_item, plan).merge(
          description: enhancement.text,
          label: label('enhanced', plan)
        )
      end

      def capability_item(capability, values)
        {
          id: capability.id,
          source: 'capability',
          title: capability.translated_title,
          description: capability.translated_description(**values),
          icon: capability.icon,
          docs_url: docs_url(capability.docs_path)
        }
      end

      def label(type, plan)
        text = type == 'add_on' ? ADD_ON_LABEL_TEXT : LABEL_TEXT.fetch(type).fetch(plan)

        { type: type, plan: plan, text: s_(text) }
      end

      # Values for the placeholders in capability descriptions. The compute minutes copy compares the
      # page's plan with the viewer's base plan.
      def description_values(plan)
        {
          plan_minutes: COMPUTE_MINUTES.fetch(plan).to_fs(:delimited),
          base_minutes: COMPUTE_MINUTES.fetch(base_plan).to_fs(:delimited),
          base_plan: s_(PLAN_NAMES.fetch(base_plan))
        }
      end

      # A docs_path may end in #section, which becomes the page anchor. The catalog spec checks
      # every docs_path points at an existing page.
      def docs_url(docs_path)
        path, anchor = docs_path.split('#', 2)

        help_page_path(path, anchor: anchor) # rubocop:disable Gitlab/DocumentationLinks/Link -- path comes from the catalog
      end
    end
  end
end
