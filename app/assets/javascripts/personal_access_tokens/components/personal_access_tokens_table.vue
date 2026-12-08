<script>
import {
  GlTable,
  GlLoadingIcon,
  GlIcon,
  GlDisclosureDropdown,
  GlDisclosureDropdownItem,
  GlTooltipDirective,
  GlSprintf,
  GlButton,
} from '@gitlab/ui';
import { timeFormattedAsDate, timeFormattedAsDateFull } from '../utils';
import { TABLE_FIELDS } from '../constants';
import PersonalAccessTokenStatusBadge from './personal_access_token_status_badge.vue';

export default {
  name: 'PersonalAccessTokensTable',
  directives: {
    GlTooltip: GlTooltipDirective,
  },
  components: {
    GlLoadingIcon,
    GlTable,
    GlIcon,
    GlDisclosureDropdown,
    GlDisclosureDropdownItem,
    GlSprintf,
    GlButton,
    PersonalAccessTokenStatusBadge,
  },
  inject: {
    granularTokensEnforced: { default: false },
  },
  props: {
    tokens: {
      type: Array,
      required: true,
    },
    loading: {
      type: Boolean,
      required: true,
    },
  },
  emits: ['select', 'rotate', 'revoke', 'duplicate'],
  methods: {
    canDuplicate(token) {
      return token.granular;
    },
    canRotate(token) {
      return token.active && (!this.granularTokensEnforced || token.granular);
    },
    canRevoke(token) {
      return token.active;
    },
    selectTargetToken(token) {
      this.$emit('select', token);
    },
    rotateTargetToken(token) {
      this.$emit('rotate', token);
    },
    revokeTargetToken(token) {
      this.$emit('revoke', token);
    },
    duplicateTargetToken(token) {
      this.$emit('duplicate', token);
    },
    expiryDate(token) {
      return timeFormattedAsDate(token.expiresAt);
    },
    expiryTimestamp(token) {
      return timeFormattedAsDateFull(token.expiresAt);
    },
    lastUsedDate(token) {
      return timeFormattedAsDate(token.lastUsedAt);
    },
    lastUsedTimestamp(token) {
      return timeFormattedAsDateFull(token.lastUsedAt);
    },
  },
  TABLE_FIELDS,
};
</script>

<template>
  <gl-table
    :items="tokens"
    :fields="$options.TABLE_FIELDS"
    :busy="loading"
    stacked="md"
    show-empty
    :empty-text="s__('AccessTokens|No access tokens')"
  >
    <template #table-busy>
      <gl-loading-icon size="md" />
    </template>

    <template #cell(name)="{ item, value }">
      <gl-button
        variant="link"
        button-text-classes="!gl-whitespace-normal gl-wrap-anywhere gl-text-right @md/panel:gl-text-left"
        @click="selectTargetToken(item)"
      >
        {{ value }}
      </gl-button>
    </template>

    <template #cell(description)="{ value }">
      <span v-if="value" class="gl-wrap-anywhere">{{ value }}</span>
      <span v-else class="gl-text-subtle">
        {{ s__('AccessTokens|No description provided.') }}
      </span>
    </template>

    <template #cell(status)="{ item }">
      <div
        class="gl-flex gl-flex-wrap gl-items-center gl-justify-end gl-gap-3 gl-text-nowrap @md/panel:gl-flex-nowrap @md/panel:gl-justify-start"
      >
        <span v-gl-tooltip="expiryTimestamp(item)" data-testid="token-expiry">
          <gl-icon name="expire" class="gl-mr-2" />
          <gl-sprintf :message="s__('AccessTokens|Expires: %{date}')">
            <template #date>{{ expiryDate(item) }}</template>
          </gl-sprintf>
        </span>
        <personal-access-token-status-badge :token="item" />
      </div>

      <div
        v-gl-tooltip.d0="lastUsedTimestamp(item)"
        class="gl-mt-3 gl-justify-self-end gl-text-nowrap @md/panel:gl-justify-self-start"
        data-testid="token-last-used"
      >
        <gl-icon name="hourglass" class="gl-mr-2" />
        <gl-sprintf :message="s__('AccessTokens|Last used: %{date}')">
          <template #date>{{ lastUsedDate(item) }}</template>
        </gl-sprintf>
      </div>
    </template>

    <template #cell(actions)="{ item }">
      <gl-disclosure-dropdown
        category="tertiary"
        icon="ellipsis_v"
        no-caret
        placement="bottom-end"
        :toggle-text="__('Actions')"
        text-sr-only
      >
        <gl-disclosure-dropdown-item @action="selectTargetToken(item)">
          <template #list-item>{{ s__('AccessTokens|View details') }}</template>
        </gl-disclosure-dropdown-item>

        <gl-disclosure-dropdown-item v-if="canDuplicate(item)" @action="duplicateTargetToken(item)">
          <template #list-item>{{ s__('AccessTokens|Duplicate') }}</template>
        </gl-disclosure-dropdown-item>

        <gl-disclosure-dropdown-item v-if="canRotate(item)" @action="rotateTargetToken(item)">
          <template #list-item>{{ s__('AccessTokens|Rotate') }}</template>
        </gl-disclosure-dropdown-item>

        <gl-disclosure-dropdown-item
          v-if="canRevoke(item)"
          variant="danger"
          @action="revokeTargetToken(item)"
        >
          <template #list-item>{{ s__('AccessTokens|Revoke') }}</template>
        </gl-disclosure-dropdown-item>
      </gl-disclosure-dropdown>
    </template>
  </gl-table>
</template>
