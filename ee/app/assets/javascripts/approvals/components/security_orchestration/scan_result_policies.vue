<script>
import { GlLink, GlButton, GlFormGroup } from '@gitlab/ui';
import { helpPagePath } from '~/helpers/help_page_helper';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import Container from '../rules/rules.vue';
import { parsePolicies, securityPoliciesQuery } from './utils';
import ScanResultPolicy from './scan_result_policy.vue';
import PolicyDetails from './policy_details.vue';

export default {
  name: 'ScanResultPolicies',
  components: {
    Container,
    CrudComponent,
    GlLink,
    GlButton,
    ScanResultPolicy,
    PolicyDetails,
    GlFormGroup,
  },
  inject: ['fullPath', 'newPolicyPath'],
  apollo: {
    securityPolicies() {
      return securityPoliciesQuery({ fullPath: this.fullPath });
    },
  },
  data() {
    return {
      securityPolicies: [],
      selectedPolicies: {},
    };
  },
  computed: {
    parsedPolicies() {
      return parsePolicies(this.securityPolicies, this.fullPath).filter((policy) => policy.enabled);
    },
    policies() {
      return this.parsedPolicies.map((policy) => ({
        ...policy,
        isSelected: Boolean(this.selectedPolicies[policy.name]),
      }));
    },
    hasPolicies() {
      return this.policies.length > 0;
    },
  },
  methods: {
    selectionChanged(index) {
      const policyName = this.parsedPolicies[index]?.name;
      if (!policyName) return;

      this.selectedPolicies = {
        ...this.selectedPolicies,
        [policyName]: !this.selectedPolicies[policyName],
      };
    },
  },
  scanResultPolicyHelpPagePath: helpPagePath(
    'user/application_security/policies/merge_request_approval_policies',
  ),
};
</script>

<template>
  <gl-form-group data-testid="security-policies-approvals">
    <crud-component
      :title="s__('SecurityOrchestration|Security Approvals')"
      icon="shield"
      :count="policies.length"
    >
      <template #description>
        {{
          s__(
            'SecurityOrchestration|Create security policies to enforce security and compliance controls that help keep your project secure.',
          )
        }}
        <gl-link :href="$options.scanResultPolicyHelpPagePath" target="_blank" class="gl-text-sm"
          >{{ __('Learn more') }}.</gl-link
        >
      </template>
      <template #actions>
        <gl-button category="secondary" size="small" :href="newPolicyPath">
          {{ s__('SecurityOrchestration|Create security policy') }}
        </gl-button>
      </template>

      <container :rules="policies">
        <template #thead="{ name, approvalsRequired, branches }">
          <tr class="!gl-table-row">
            <th class="!gl-w-1/2">{{ name }}</th>
            <th>{{ branches }}</th>
            <th>{{ approvalsRequired }}</th>
            <th></th>
          </tr>
        </template>
        <template #tbody>
          <tr v-if="!hasPolicies">
            <td colspan="4" class="gl-p-5 gl-text-center gl-text-subtle">
              {{ s__("SecurityOrchestration|You don't have any security policies yet") }}.
            </td>
          </tr>
          <template v-for="(policy, index) in policies" v-else>
            <scan-result-policy
              :key="`${policy.name}-policy`"
              :policy="policy"
              @toggle="selectionChanged(index)"
            />
            <policy-details :key="`${policy.name}-details`" :policy="policy" />
          </template>
        </template>
      </container>
    </crud-component>
  </gl-form-group>
</template>
