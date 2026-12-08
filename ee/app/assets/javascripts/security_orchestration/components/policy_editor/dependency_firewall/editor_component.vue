<script>
import { s__ } from '~/locale';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import { extractPolicyContent, fromYaml } from 'ee/security_orchestration/components/utils';
import {
  policyBodyToYaml,
  policyToYaml,
} from 'ee/security_orchestration/components/policy_editor/utils';
import { SECURITY_POLICY_ACTIONS, RULE_SECTION_DISABLE_ERROR } from '../constants';
import EditorLayout from '../editor_layout.vue';
import DisabledSection from '../disabled_section.vue';
import { DEPENDENCY_FIREWALL_POLICY_TYPE } from '../../constants';
import { ENFORCEMENT_WARN } from './constants';
import RuleList from './rule/rule_list.vue';
import BypassSettings from './advanced_settings/bypass_settings.vue';
import SectionHeading from './components/section_heading.vue';
import PolicyDetailsCard from './components/policy_details_card.vue';
import PolicyScopeCard from './components/policy_scope_card.vue';

export const DEFAULT_DEPENDENCY_FIREWALL_POLICY = `dependency_firewall_policy:
  - name: ''
    description: ''
    enabled: true
    # \`enforced\` blocks the download when a rule matches.
    # \`warn\` allows the download and records a warning.
    enforcement_type: warn
    policy_scope:
      projects:
        excluding: []
    # Add at least one rule by checking one of the rule cards below.
    rules: []
`;

export default {
  name: 'DependencyFirewallEditorComponent',
  SECURITY_POLICY_ACTIONS,
  i18n: {
    RULE_SECTION_DISABLE_ERROR,
  },
  components: {
    EditorLayout,
    DisabledSection,
    RuleList,
    BypassSettings,
    SectionHeading,
    PolicyDetailsCard,
    PolicyScopeCard,
  },
  mixins: [glFeatureFlagsMixin()],
  props: {
    existingPolicy: {
      type: Object,
      required: false,
      default: null,
    },
    isCreating: {
      type: Boolean,
      required: true,
    },
    isDeleting: {
      type: Boolean,
      required: true,
    },
    isEditing: {
      type: Boolean,
      required: true,
    },
    selectedPolicyType: {
      type: String,
      required: true,
    },
  },
  emits: ['save'],
  data() {
    const yamlEditorValue = this.existingPolicy
      ? policyToYaml(this.existingPolicy, this.selectedPolicyType)
      : DEFAULT_DEPENDENCY_FIREWALL_POLICY;

    const policy = fromYaml({ manifest: yamlEditorValue, type: DEPENDENCY_FIREWALL_POLICY_TYPE });

    return {
      policy,
      yamlEditorValue,
    };
  },
  computed: {
    packageVersionEnabled() {
      return Boolean(this.glFeatures.dependencyFirewallPackageVersion);
    },
    rulesSubtitle() {
      return this.packageVersionEnabled
        ? s__('SecurityOrchestration|Four kinds of rule, all in one policy.')
        : s__('SecurityOrchestration|Three kinds of rule, all in one policy.');
    },
    parsingError() {
      return Boolean(this.yamlEditorValue) && Object.keys(this.policy).length === 0;
    },
    rules() {
      return this.policy.rules || [];
    },
    enforcementType() {
      return this.policy.enforcement_type || ENFORCEMENT_WARN;
    },
    bypassSettings() {
      return this.policy.bypass_settings || {};
    },
  },
  methods: {
    updateYamlEditorValue(policy) {
      this.yamlEditorValue = policyToYaml(policy, this.selectedPolicyType);
    },
    updateRules(rules) {
      this.policy = { ...this.policy, rules };
      this.updateYamlEditorValue(this.policy);
    },
    updateEnforcementType(enforcementType) {
      this.policy = { ...this.policy, enforcement_type: enforcementType };
      this.updateYamlEditorValue(this.policy);
    },
    async handleModifyPolicy(action) {
      const policy = extractPolicyContent({
        manifest: this.yamlEditorValue,
        type: this.selectedPolicyType,
        withType: true,
      });

      this.$emit('save', {
        action,
        policy: policyBodyToYaml(policy),
      });
    },
    areManifestsEqual(manifest) {
      return policyToYaml(this.policy, this.selectedPolicyType) === manifest;
    },
    handleUpdateYaml(manifest) {
      // The underlying Monaco editor fires this on any content change, including
      // when we set its :value ourselves via updateYamlEditorValue() below (e.g.
      // after a rule edit). Re-parsing that echo would round-trip `policy` through
      // YAML text, which has no `id` field, so every rule/action would get a fresh
      // id from fromYaml's addIdsToPolicy - breaking `:key="rule.id"` in rule_list.vue
      // and force-remounting the whole rule subtree (dropping focus mid-edit).
      // Matches the same guard already used in pipeline_execution and
      // vulnerability_management's editor_component.vue for this exact bug class.
      if (this.areManifestsEqual(manifest)) {
        return;
      }

      this.yamlEditorValue = manifest;
      this.policy = fromYaml({ manifest, type: DEPENDENCY_FIREWALL_POLICY_TYPE });
    },
    handleRemoveProperty(property) {
      const { [property]: removedProperty, ...updatedPolicy } = this.policy;
      this.policy = updatedPolicy;
      this.updateYamlEditorValue(this.policy);
    },
    handleUpdateProperty(property, value) {
      // Assign via a new object (not `this.policy[property] = value`): bypass_settings
      // isn't in the default policy, and Vue 2 doesn't react to adding a brand-new
      // property by plain mutation, only to reassigning the object.
      this.policy = { ...this.policy, [property]: value };
      this.updateYamlEditorValue(this.policy);
    },
  },
};
</script>
<template>
  <editor-layout
    :is-editing="isEditing"
    :is-removing-policy="isDeleting"
    :is-updating-policy="isCreating"
    :policy="policy"
    :yaml-editor-value="yamlEditorValue"
    @remove-policy="handleModifyPolicy($options.SECURITY_POLICY_ACTIONS.REMOVE)"
    @save-policy="handleModifyPolicy"
    @remove-property="handleRemoveProperty"
    @update-property="handleUpdateProperty"
    @update-yaml="handleUpdateYaml"
  >
    <template #policy-details>
      <policy-details-card
        :policy="policy"
        :enforcement-type="enforcementType"
        :has-parsing-error="parsingError"
        @update-property="handleUpdateProperty"
        @change-enforcement-type="updateEnforcementType"
      />
    </template>

    <!-- The scope lives at the bottom of the form in this policy's design, so the layout's
         own scope slot is deliberately emptied rather than filled. -->
    <template #policy-scope>
      <span class="gl-hidden" data-testid="policy-scope-moved"></span>
    </template>

    <template #rules>
      <disabled-section :disabled="parsingError" :error="$options.i18n.RULE_SECTION_DISABLE_ERROR">
        <template #title>
          <section-heading
            :title="s__('SecurityOrchestration|What should it look for?')"
            :subtitle="rulesSubtitle"
          />
        </template>
        <rule-list :rules="rules" @changed="updateRules" />
      </disabled-section>
    </template>

    <template #settings>
      <disabled-section :disabled="parsingError" :error="$options.i18n.RULE_SECTION_DISABLE_ERROR">
        <template #title>
          <section-heading
            :title="s__('SecurityOrchestration|Who can bypass it?')"
            :subtitle="
              s__(
                'SecurityOrchestration|A listed user or access token is allowed through, and the audit event records the bypass.',
              )
            "
          />
        </template>
        <bypass-settings :bypass-settings="bypassSettings" @changed="handleUpdateProperty" />
      </disabled-section>

      <section-heading
        :title="s__('SecurityOrchestration|Which groups and projects should it apply to?')"
        :subtitle="
          s__(
            'SecurityOrchestration|A policy normally applies only where it is defined. The dependency firewall lets one policy cover a tree.',
          )
        "
      />

      <policy-scope-card
        :policy-scope="policy.policy_scope"
        :has-parsing-error="parsingError"
        @update-property="handleUpdateProperty"
        @remove-property="handleRemoveProperty"
      />
    </template>
  </editor-layout>
</template>
