<script>
import { GlIcon, GlTooltipDirective, GlButton, GlAttributeList, GlBadge } from '@gitlab/ui';
import { MountingPortal } from 'portal-vue';
import CrudComponent from '~/vue_shared/components/crud_component.vue';
import DynamicPanel from '~/vue_shared/components/dynamic_panel.vue';
import DetailLayout from '~/vue_shared/components/detail_layout.vue';
import { s__, sprintf } from '~/locale';
import { timeFormattedAsDate, timeFormattedAsDateFull } from '../utils';
import PersonalAccessTokenStatusBadge from './personal_access_token_status_badge.vue';
import PersonalAccessTokenGranularScopes from './personal_access_token_granular_scopes.vue';
import PersonalAccessTokenLegacyScopes from './personal_access_token_legacy_scopes.vue';

export default {
  name: 'PersonalAccessTokenDrawer',
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  components: {
    DynamicPanel,
    MountingPortal,
    DetailLayout,
    CrudComponent,
    GlIcon,
    GlButton,
    GlAttributeList,
    GlBadge,
    PersonalAccessTokenStatusBadge,
    PersonalAccessTokenGranularScopes,
    PersonalAccessTokenLegacyScopes,
  },
  inject: {
    granularTokensEnforced: { default: false },
  },
  props: {
    token: {
      type: Object,
      required: false,
      default: () => ({}),
    },
  },
  emits: ['close', 'rotate', 'revoke', 'duplicate'],
  computed: {
    isTokenActive() {
      return this.token?.active;
    },
    isTokenGranular() {
      return this.token?.granular;
    },
    canRotate() {
      return this.isTokenActive && (!this.granularTokensEnforced || this.isTokenGranular);
    },
    expiryDate() {
      return timeFormattedAsDate(this.token.expiresAt);
    },
    expiryTimestamp() {
      return timeFormattedAsDateFull(this.token.expiresAt);
    },
    lastUsedDate() {
      return timeFormattedAsDate(this.token.lastUsedAt);
    },
    lastUsedTimestamp() {
      return timeFormattedAsDateFull(this.token.lastUsedAt);
    },
    createdDate() {
      return timeFormattedAsDate(this.token.createdAt);
    },
    createdTimestamp() {
      return timeFormattedAsDateFull(this.token.createdAt);
    },
    createdOnText() {
      return sprintf(s__('AccessTokens|Created on %{date}'), {
        date: this.createdDate,
      });
    },
    attributesList() {
      return [
        {
          icon: 'token',
          label: s__('AccessTokens|Type'),
          text: this.isTokenGranular
            ? s__('AccessTokens|Fine-grained token')
            : s__('AccessTokens|Legacy token'),
        },
        {
          icon: 'text-description',
          label: s__('AccessTokens|Description'),
          text: this.token.description || s__('AccessTokens|No description provided.'),
        },
        { icon: 'expire', type: 'expiresAt', label: s__('AccessTokens|Expires'), text: '' },
        { icon: 'history', type: 'lastUsedAt', label: s__('AccessTokens|Last used'), text: '' },
        { icon: 'earth', type: 'ipUsage', label: s__('AccessTokens|IP Usage'), text: '' },
      ];
    },
  },
  methods: {
    handleRotate() {
      this.$emit('rotate', this.token);
    },
    handleRevoke() {
      this.$emit('revoke', this.token);
    },
  },
  i18n: {
    rotate: s__('AccessTokens|Rotate'),
    duplicate: s__('AccessTokens|Duplicate'),
  },
};
</script>

<template>
  <mounting-portal v-if="Boolean(token)" mount-to="#contextual-panel-portal" append>
    <dynamic-panel
      :header="s__('AccessTokens|Personal access token detail')"
      @close="$emit('close')"
    >
      <template #actions>
        <template v-if="isTokenActive">
          <gl-button
            variant="danger"
            category="tertiary"
            size="small"
            data-testid="revoke-token"
            @click="handleRevoke"
          >
            {{ s__('AccessTokens|Revoke') }}
          </gl-button>

          <gl-button
            v-if="canRotate"
            v-gl-tooltip.bottom="$options.i18n.rotate"
            category="tertiary"
            size="small"
            icon="retry"
            :aria-label="$options.i18n.rotate"
            data-testid="rotate-token"
            @click="handleRotate"
          />
        </template>

        <gl-button
          v-if="isTokenGranular"
          v-gl-tooltip.bottom="$options.i18n.duplicate"
          category="tertiary"
          size="small"
          icon="copy-to-clipboard"
          data-testid="duplicate-token"
          :aria-label="$options.i18n.duplicate"
          @click="$emit('duplicate', token)"
        />
      </template>

      <detail-layout :heading="token.name">
        <template #description>
          <personal-access-token-status-badge :token="token" />
          <gl-badge v-if="token.sudo" variant="neutral" data-testid="token-sudo-badge">
            {{ s__('AccessTokens|Sudo') }}
          </gl-badge>
          <span v-gl-tooltip="createdTimestamp" data-testid="token-created-on">
            {{ createdOnText }}
          </span>
        </template>

        <gl-attribute-list :items="attributesList" class="gl-mt-4" description-class="gl-ml-6">
          <template #description="{ item }">
            <template v-if="item.type === 'expiresAt'">
              <span v-gl-tooltip="expiryTimestamp" data-testid="token-expiry">
                {{ expiryDate }}
              </span>
            </template>

            <template v-else-if="item.type === 'lastUsedAt'">
              <span v-gl-tooltip="lastUsedTimestamp" data-testid="token-last-used">
                {{ lastUsedDate }}
              </span>
            </template>

            <template v-else-if="item.type === 'ipUsage'">
              <template v-if="token.lastUsedIps.length">
                <div v-for="(ip, index) in token.lastUsedIps" :key="index" class="gl-mb-2">
                  {{ ip }}
                </div>
              </template>
              <template v-else>
                <span class="gl-text-subtle">{{
                  s__('AccessTokens|No IP activity recorded yet.')
                }}</span>
              </template>
            </template>
          </template>
        </gl-attribute-list>

        <crud-component class="gl-mt-5">
          <template #title>
            <gl-icon name="token-permissions" />
            <span>{{ s__('AccessTokens|Scopes') }}</span>
          </template>

          <personal-access-token-granular-scopes v-if="isTokenGranular" :scopes="token.scopes" />
          <personal-access-token-legacy-scopes v-else :scopes="token.scopes" />
        </crud-component>
      </detail-layout>
    </dynamic-panel>
  </mounting-portal>
</template>
