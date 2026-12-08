# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewall::Availability, feature_category: :dependency_firewall do
  let_it_be_with_reload(:root_group) { create(:group) }
  let_it_be(:subgroup) { create(:group, parent: root_group) }
  let_it_be_with_reload(:project) { create(:project, group: subgroup) }

  describe '.available?' do
    before do
      stub_feature_flags(dependency_firewall_access: root_group)
    end

    it 'is true when the flag and the license are both present' do
      stub_licensed_features(dependency_firewall: true)

      expect(described_class.available?(project)).to be(true)
    end

    it 'is false without the license' do
      stub_licensed_features(dependency_firewall: false)

      expect(described_class.available?(project)).to be(false)
    end

    it 'is false without the flag' do
      stub_feature_flags(dependency_firewall_access: false)
      stub_licensed_features(dependency_firewall: true)

      expect(described_class.available?(project)).to be(false)
    end

    it 'is false for a nil container, whatever the global flag state' do
      stub_licensed_features(dependency_firewall: true)

      expect(described_class.available?(nil)).to be(false)
    end
  end

  describe '.access_enabled_for_root_id?' do
    let_it_be(:other_root) { create(:group) }

    before do
      stub_feature_flags(dependency_firewall_access: root_group)
    end

    it 'checks the flag for the root group id without loading the group', :aggregate_failures do
      recorder = ActiveRecord::QueryRecorder.new do
        expect(described_class.access_enabled_for_root_id?(root_group.id)).to be(true)
        expect(described_class.access_enabled_for_root_id?(other_root.id)).to be(false)
      end

      expect(recorder.count).to eq(0)
    end
  end

  describe '.access_possibly_enabled?' do
    it 'is true when the flag is enabled for some root group' do
      stub_feature_flags(dependency_firewall_access: root_group)

      expect(described_class.access_possibly_enabled?).to be(true)
    end

    it 'is true when the flag is enabled for everyone' do
      stub_feature_flags(dependency_firewall_access: true)

      expect(described_class.access_possibly_enabled?).to be(true)
    end

    it 'is false when the flag has never been set', :clean_gitlab_redis_feature_flag, stub_feature_flags: false do
      expect(described_class.access_possibly_enabled?).to be(false)
    end
  end

  describe '.access_enabled?' do
    context 'when the flag is disabled' do
      before do
        stub_feature_flags(dependency_firewall_access: false)
      end

      it 'is false for every container', :aggregate_failures do
        expect(described_class.access_enabled?(root_group)).to be(false)
        expect(described_class.access_enabled?(subgroup)).to be(false)
        expect(described_class.access_enabled?(project)).to be(false)
      end
    end

    context 'when the flag is enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_access: root_group)
      end

      it 'covers the group, its subgroups and its projects', :aggregate_failures do
        expect(described_class.access_enabled?(root_group)).to be(true)
        expect(described_class.access_enabled?(subgroup)).to be(true)
        expect(described_class.access_enabled?(project)).to be(true)
      end
    end

    context 'when the flag is enabled for a subgroup instead of the top-level group' do
      before do
        stub_feature_flags(dependency_firewall_access: subgroup)
      end

      it 'is false, so only one enablement on the top-level group is needed', :aggregate_failures do
        expect(described_class.access_enabled?(subgroup)).to be(false)
        expect(described_class.access_enabled?(project)).to be(false)
      end
    end

    context 'when the flag is enabled for the project instead of the top-level group' do
      before do
        stub_feature_flags(dependency_firewall_access: project)
      end

      it 'is false, so only one enablement on the top-level group is needed' do
        expect(described_class.access_enabled?(project)).to be(false)
      end
    end

    context 'with a nil container' do
      it 'falls back to the global gate', :aggregate_failures do
        stub_feature_flags(dependency_firewall_access: true)

        expect(described_class.access_enabled?(nil)).to be(true)

        stub_feature_flags(dependency_firewall_access: false)

        expect(described_class.access_enabled?(nil)).to be(false)
      end
    end
  end

  describe '.age_rule_enabled?' do
    context 'when the flag is disabled' do
      before do
        stub_feature_flags(dependency_firewall_age_rule: false)
      end

      it 'is false for every container', :aggregate_failures do
        expect(described_class.age_rule_enabled?(root_group)).to be(false)
        expect(described_class.age_rule_enabled?(subgroup)).to be(false)
        expect(described_class.age_rule_enabled?(project)).to be(false)
      end
    end

    context 'when the flag is enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_age_rule: root_group)
      end

      it 'covers the group, its subgroups and its projects', :aggregate_failures do
        expect(described_class.age_rule_enabled?(root_group)).to be(true)
        expect(described_class.age_rule_enabled?(subgroup)).to be(true)
        expect(described_class.age_rule_enabled?(project)).to be(true)
      end
    end

    context 'when the flag is enabled for a subgroup instead of the top-level group' do
      before do
        stub_feature_flags(dependency_firewall_age_rule: subgroup)
      end

      it 'is false, so only one enablement on the top-level group is needed', :aggregate_failures do
        expect(described_class.age_rule_enabled?(subgroup)).to be(false)
        expect(described_class.age_rule_enabled?(project)).to be(false)
      end
    end

    context 'with a nil container' do
      it 'falls back to the global gate', :aggregate_failures do
        stub_feature_flags(dependency_firewall_age_rule: true)

        expect(described_class.age_rule_enabled?(nil)).to be(true)

        stub_feature_flags(dependency_firewall_age_rule: false)

        expect(described_class.age_rule_enabled?(nil)).to be(false)
      end
    end
  end

  describe '.age_rules_enabled?' do
    context 'when both flags are enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_access: root_group, dependency_firewall_age_rule: root_group)
      end

      it 'covers the group, its subgroups and its projects', :aggregate_failures do
        expect(described_class.age_rules_enabled?(root_group)).to be(true)
        expect(described_class.age_rules_enabled?(subgroup)).to be(true)
        expect(described_class.age_rules_enabled?(project)).to be(true)
      end
    end

    context 'when only the access flag is enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_access: root_group, dependency_firewall_age_rule: false)
      end

      it 'is false for every container', :aggregate_failures do
        expect(described_class.age_rules_enabled?(root_group)).to be(false)
        expect(described_class.age_rules_enabled?(project)).to be(false)
      end
    end

    context 'when only the age rule flag is enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_access: false, dependency_firewall_age_rule: root_group)
      end

      it 'is false for every container', :aggregate_failures do
        expect(described_class.age_rules_enabled?(root_group)).to be(false)
        expect(described_class.age_rules_enabled?(project)).to be(false)
      end
    end

    context 'when the flags are enabled for different groups' do
      before do
        stub_feature_flags(dependency_firewall_access: root_group, dependency_firewall_age_rule: create(:group))
      end

      it 'is false for every container', :aggregate_failures do
        expect(described_class.age_rules_enabled?(root_group)).to be(false)
        expect(described_class.age_rules_enabled?(project)).to be(false)
      end
    end
  end

  describe '.fallback_behavior_enabled?' do
    context 'when the fallback behavior flag has never been set', :clean_gitlab_redis_feature_flag,
      stub_feature_flags: false do
      before do
        stub_feature_flags(dependency_firewall_access: true)
      end

      it 'is false for every container', :aggregate_failures do
        expect(described_class.fallback_behavior_enabled?(root_group)).to be(false)
        expect(described_class.fallback_behavior_enabled?(subgroup)).to be(false)
        expect(described_class.fallback_behavior_enabled?(project)).to be(false)
        expect(described_class.fallback_behavior_enabled?(nil)).to be(false)
      end
    end

    context 'when both flags are enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_access: root_group, dependency_firewall_fallback_behavior: root_group)
      end

      it 'covers the group, its subgroups and its projects', :aggregate_failures do
        expect(described_class.fallback_behavior_enabled?(root_group)).to be(true)
        expect(described_class.fallback_behavior_enabled?(subgroup)).to be(true)
        expect(described_class.fallback_behavior_enabled?(project)).to be(true)
      end
    end

    context 'when the fallback behavior flag is enabled for a subgroup instead of the top-level group' do
      before do
        stub_feature_flags(dependency_firewall_access: root_group, dependency_firewall_fallback_behavior: subgroup)
      end

      it 'is false, so only one enablement on the top-level group is needed', :aggregate_failures do
        expect(described_class.fallback_behavior_enabled?(subgroup)).to be(false)
        expect(described_class.fallback_behavior_enabled?(project)).to be(false)
      end
    end

    context 'when only the fallback behavior flag is enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_access: false, dependency_firewall_fallback_behavior: root_group)
      end

      it 'is false for every container', :aggregate_failures do
        expect(described_class.fallback_behavior_enabled?(root_group)).to be(false)
        expect(described_class.fallback_behavior_enabled?(project)).to be(false)
      end
    end
  end

  describe '.package_version_enabled?' do
    context 'when the flag is disabled' do
      before do
        stub_feature_flags(dependency_firewall_package_version: false)
      end

      it 'is false for every container', :aggregate_failures do
        expect(described_class.package_version_enabled?(root_group)).to be(false)
        expect(described_class.package_version_enabled?(subgroup)).to be(false)
        expect(described_class.package_version_enabled?(project)).to be(false)
      end
    end

    context 'when the flag is enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_package_version: root_group)
      end

      it 'covers the group, its subgroups and its projects', :aggregate_failures do
        expect(described_class.package_version_enabled?(root_group)).to be(true)
        expect(described_class.package_version_enabled?(subgroup)).to be(true)
        expect(described_class.package_version_enabled?(project)).to be(true)
      end
    end

    context 'when the flag is enabled for a subgroup instead of the top-level group' do
      before do
        stub_feature_flags(dependency_firewall_package_version: subgroup)
      end

      it 'is false, so only one enablement on the top-level group is needed', :aggregate_failures do
        expect(described_class.package_version_enabled?(subgroup)).to be(false)
        expect(described_class.package_version_enabled?(project)).to be(false)
      end
    end

    context 'with a nil container' do
      context 'when the flag is enabled globally' do
        before do
          stub_feature_flags(dependency_firewall_package_version: true)
        end

        it 'is true' do
          expect(described_class.package_version_enabled?(nil)).to be(true)
        end
      end

      context 'when the flag is disabled globally' do
        before do
          stub_feature_flags(dependency_firewall_package_version: false)
        end

        it 'is false' do
          expect(described_class.package_version_enabled?(nil)).to be(false)
        end
      end
    end
  end

  describe '.package_version_rules_enabled?' do
    context 'when both flags are enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_access: root_group, dependency_firewall_package_version: root_group)
      end

      it 'covers the group, its subgroups and its projects', :aggregate_failures do
        expect(described_class.package_version_rules_enabled?(root_group)).to be(true)
        expect(described_class.package_version_rules_enabled?(subgroup)).to be(true)
        expect(described_class.package_version_rules_enabled?(project)).to be(true)
      end
    end

    context 'when only the access flag is enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_access: root_group, dependency_firewall_package_version: false)
      end

      it 'is false for every container', :aggregate_failures do
        expect(described_class.package_version_rules_enabled?(root_group)).to be(false)
        expect(described_class.package_version_rules_enabled?(project)).to be(false)
      end
    end

    context 'when only the package_version flag is enabled for the root group' do
      before do
        stub_feature_flags(dependency_firewall_access: false, dependency_firewall_package_version: root_group)
      end

      it 'is false for every container', :aggregate_failures do
        expect(described_class.package_version_rules_enabled?(root_group)).to be(false)
        expect(described_class.package_version_rules_enabled?(project)).to be(false)
      end
    end

    context 'when the flags are enabled for different groups' do
      before do
        stub_feature_flags(dependency_firewall_access: root_group, dependency_firewall_package_version: create(:group))
      end

      it 'is false for every container', :aggregate_failures do
        expect(described_class.package_version_rules_enabled?(root_group)).to be(false)
        expect(described_class.package_version_rules_enabled?(project)).to be(false)
      end
    end
  end

  describe '.namespace_configurable?' do
    before do
      stub_feature_flags(dependency_firewall_access: root_group)
      stub_licensed_features(dependency_firewall: true)
      stub_saas_features(dependency_firewall: true)
    end

    it 'is true for a root group' do
      expect(described_class.namespace_configurable?(root_group)).to be(true)
    end

    it 'is false for a subgroup' do
      expect(described_class.namespace_configurable?(subgroup)).to be(false)
    end

    it 'is false when the SaaS feature is unavailable' do
      stub_saas_features(dependency_firewall: false)

      expect(described_class.namespace_configurable?(root_group)).to be(false)
    end

    it 'is false without the license' do
      stub_licensed_features(dependency_firewall: false)

      expect(described_class.namespace_configurable?(root_group)).to be(false)
    end

    it 'is false without the flag' do
      stub_feature_flags(dependency_firewall_access: false)

      expect(described_class.namespace_configurable?(root_group)).to be(false)
    end

    it 'is false for a nil group' do
      expect(described_class.namespace_configurable?(nil)).to be(false)
    end

    # The toggle would be impossible to switch on if its own surface depended on it.
    it 'does not depend on the namespace setting' do
      root_group.namespace_settings.update!(dependency_firewall_enabled: false)

      expect(described_class.namespace_configurable?(root_group)).to be(true)
    end
  end

  describe '.instance_configurable?' do
    before do
      stub_licensed_features(dependency_firewall: true)
      stub_saas_features(dependency_firewall: false)
    end

    it 'is true with the license and the flag' do
      expect(described_class.instance_configurable?).to be(true)
    end

    it 'is false on .com, which enables per namespace instead' do
      stub_saas_features(dependency_firewall: true)

      expect(described_class.instance_configurable?).to be(false)
    end

    it 'is false without the license' do
      stub_licensed_features(dependency_firewall: false)

      expect(described_class.instance_configurable?).to be(false)
    end

    it 'is false without the flag' do
      stub_feature_flags(dependency_firewall_access: false)

      expect(described_class.instance_configurable?).to be(false)
    end
  end

  describe '.enforced_for?' do
    before do
      stub_feature_flags(dependency_firewall_access: root_group)
      stub_licensed_features(dependency_firewall: true)
    end

    context 'on .com, reading the namespace toggle' do
      before do
        stub_saas_features(dependency_firewall: true)
        root_group.namespace_settings.update!(dependency_firewall_enabled: true)
      end

      it 'is true with the flag, the license and the setting' do
        expect(described_class.enforced_for?(project)).to be(true)
      end

      it 'is false when the root group setting is off' do
        root_group.namespace_settings.update!(dependency_firewall_enabled: false)

        expect(described_class.enforced_for?(project)).to be(false)
      end

      it 'ignores the instance toggle' do
        root_group.namespace_settings.update!(dependency_firewall_enabled: false)
        stub_ee_application_setting(dependency_firewall_enabled: true)

        expect(described_class.enforced_for?(project)).to be(false)
      end

      it 'is false without the license' do
        stub_licensed_features(dependency_firewall: false)

        expect(described_class.enforced_for?(project)).to be(false)
      end

      it 'is false without the flag' do
        stub_feature_flags(dependency_firewall_access: false)

        expect(described_class.enforced_for?(project)).to be(false)
      end
    end

    context 'on self-managed, reading the instance toggle' do
      before do
        stub_saas_features(dependency_firewall: false)
        stub_ee_application_setting(dependency_firewall_enabled: true)
      end

      it 'is true with the flag, the license and the setting' do
        expect(described_class.enforced_for?(project)).to be(true)
      end

      it 'is false when the instance setting is off' do
        stub_ee_application_setting(dependency_firewall_enabled: false)

        expect(described_class.enforced_for?(project)).to be(false)
      end

      it 'ignores a stray namespace toggle' do
        stub_ee_application_setting(dependency_firewall_enabled: false)
        root_group.namespace_settings.update!(dependency_firewall_enabled: true)

        expect(described_class.enforced_for?(project)).to be(false)
      end
    end

    context 'with a nil container' do
      it 'is false even when the flag is enabled globally' do
        expect(described_class.enforced_for?(nil)).to be(false)
      end
    end
  end

  context 'with monitor mode' do
    let(:containers) { [root_group, subgroup, project] }

    before do
      stub_feature_flags(dependency_firewall_access: root_group)
      stub_licensed_features(dependency_firewall: true)
      stub_saas_features(dependency_firewall: true)
    end

    def add_history
      create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: root_group.id)
    end

    describe '.mode_for' do
      it 'is :enforce when the setting is on' do
        root_group.namespace_settings.update!(dependency_firewall_enabled: true)

        expect(containers.map { |c| described_class.mode_for(c) }).to all(eq(:enforce))
      end

      it 'is :monitor when the setting is off and the group has enforcement history' do
        add_history

        expect(containers.map { |c| described_class.mode_for(c) }).to all(eq(:monitor))
      end

      it 'is :off when the setting is off and the group has no history, even when another group has' do
        create(:dependency_firewall_enforcement_period, :monitoring)

        expect(containers.map { |c| described_class.mode_for(c) }).to all(eq(:off))
      end

      it 'is :off when the firewall is not available, even with history' do
        add_history
        stub_licensed_features(dependency_firewall: false)

        expect(containers.map { |c| described_class.mode_for(c) }).to all(eq(:off))
      end

      context 'when dependency_firewall_monitor_mode is disabled' do
        before do
          stub_feature_flags(dependency_firewall_monitor_mode: false)
        end

        it 'is :off even with history' do
          add_history

          expect(containers.map { |c| described_class.mode_for(c) }).to all(eq(:off))
        end
      end

      it 'is :off for a nil container' do
        expect(described_class.mode_for(nil)).to eq(:off)
      end
    end

    describe '.monitored_for?' do
      it 'is true in monitor mode' do
        add_history

        expect(described_class.monitored_for?(project)).to be(true)
      end

      it 'is false when enforcing' do
        add_history
        root_group.namespace_settings.update!(dependency_firewall_enabled: true)

        expect(described_class.monitored_for?(project)).to be(false)
      end

      it 'is false when off' do
        expect(described_class.monitored_for?(project)).to be(false)
      end
    end

    describe '.accessible_for?' do
      it 'is true when the setting is on' do
        root_group.namespace_settings.update!(dependency_firewall_enabled: true)

        expect(containers.map { |c| described_class.accessible_for?(c) }).to all(be(true))
      end

      it 'is true when the setting is off and the group has history' do
        add_history

        expect(containers.map { |c| described_class.accessible_for?(c) }).to all(be(true))
      end

      it 'is false when the setting is off and the group has no history' do
        expect(described_class.accessible_for?(project)).to be(false)
      end

      context 'when dependency_firewall_monitor_mode is disabled' do
        before do
          stub_feature_flags(dependency_firewall_monitor_mode: false)
        end

        it 'is false with history' do
          add_history

          expect(described_class.accessible_for?(project)).to be(false)
        end
      end

      it 'is false when the firewall is not available' do
        root_group.namespace_settings.update!(dependency_firewall_enabled: true)
        stub_licensed_features(dependency_firewall: false)

        expect(described_class.accessible_for?(project)).to be(false)
      end

      it 'does not reuse the mode memoized earlier in the request', :request_store do
        described_class.mode_for(project)
        add_history

        expect(described_class.accessible_for?(project)).to be(true)
      end
    end

    describe 'enforcement history cache', :use_clean_rails_memory_store_caching do
      def history_queries
        ActiveRecord::QueryRecorder.new { described_class.accessible_for?(project) }
          .log.grep(/dependency_firewall_enforcement_periods/)
      end

      it 'answers a later lookup from the cache once history is found' do
        add_history
        described_class.accessible_for?(project)

        expect(history_queries).to be_empty
      end

      it 'looks again after finding no history', :aggregate_failures do
        expect(described_class.accessible_for?(project)).to be(false)

        add_history

        expect(described_class.accessible_for?(project)).to be(true)
      end
    end
  end
end
