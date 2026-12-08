<script>
import { GlAlert } from '@gitlab/ui';
import { uniqueId } from 'lodash-es';
import { MountingPortal } from 'portal-vue';
import { fetchPolicies } from '~/lib/graphql';
import { getPageParams } from '~/packages_and_registries/shared/utils';
import DynamicPanel from '~/vue_shared/components/dynamic_panel.vue';
import { NAMESPACE_PERMISSION_CREATE_REPOSITORY, SIGNING_KEYS_PAGE_SIZE } from '../../constants';
import getRpmSigningKeysQuery from '../../graphql/queries/get_rpm_signing_keys.query.graphql';
import { permissionAllows } from '../../graphql/utils/permissions';
import RpmSigningKeyForm from './rpm_signing_key_form.vue';
import SigningKeysCard from './signing_keys_card.vue';

export default {
  name: 'ArtifactRegistrySigningKeysPanel',
  components: {
    DynamicPanel,
    GlAlert,
    MountingPortal,
    RpmSigningKeyForm,
    SigningKeysCard,
  },
  inject: {
    organizationGid: {},
    isRegistryReadOnly: { default: false },
  },
  props: {
    open: {
      type: Boolean,
      required: true,
    },
    permissions: {
      type: Object,
      required: false,
      default: null,
    },
  },
  emits: ['close'],
  data() {
    return {
      headingId: uniqueId('signing-keys-panel-heading-'),
      rpmSigningKeys: undefined,
      pageCursor: {},
    };
  },
  apollo: {
    rpmSigningKeys: {
      query: getRpmSigningKeysQuery,
      fetchPolicy: fetchPolicies.CACHE_AND_NETWORK,
      variables() {
        return {
          organizationId: this.organizationGid,
          first: SIGNING_KEYS_PAGE_SIZE,
          ...getPageParams(this.pageCursor, SIGNING_KEYS_PAGE_SIZE),
        };
      },
      skip() {
        return !this.open;
      },
      update({ organization }) {
        return organization?.artifactRegistry?.rpmSigningKeys ?? null;
      },
      error() {
        this.rpmSigningKeys = null;
      },
      // A failed re-read still carries the previous keys, which `update` re-applies after `error`;
      // this runs last, so the clear sticks. The alert replacing the card can drop focus to
      // <body>, so take it back, but never from elsewhere on the page.
      result({ error }) {
        if (!error) return;

        this.rpmSigningKeys = null;
        this.$nextTick(() => {
          if (document.activeElement === document.body) this.focus();
        });
      },
    },
  },
  computed: {
    isLoadingRpm() {
      // Keep the keys from the last open on screen while the refetch runs.
      return this.$apollo.queries.rpmSigningKeys.loading && !this.rpmSigningKeys;
    },
    isFetchingRpm() {
      return this.$apollo.queries.rpmSigningKeys.loading;
    },
    isRpmUnavailable() {
      return !this.isLoadingRpm && this.rpmSigningKeys === null;
    },
    canAddKeys() {
      return (
        !this.isRegistryReadOnly &&
        permissionAllows(this.permissions, NAMESPACE_PERMISSION_CREATE_REPOSITORY)
      );
    },
  },
  watch: {
    open(open) {
      if (open) {
        this.focus();
      } else {
        // Reset on close, not open, so reopening does not fetch the old page first.
        this.pageCursor = {};
      }
    },
  },
  mounted() {
    document.addEventListener('keydown', this.handleKeydown);
  },
  beforeUnmount() {
    document.removeEventListener('keydown', this.handleKeydown);
  },
  methods: {
    focus() {
      this.$nextTick(() => this.$refs.panel?.$el.focus());
    },
    hasPriorEscapeHandler() {
      const active = document.activeElement;

      return (
        document.body.classList.contains('modal-open') ||
        document.querySelector('.gl-drawer') != null ||
        ['INPUT', 'TEXTAREA', 'SELECT'].includes(active?.tagName)
      );
    },
    handleKeydown({ key }) {
      if (key === 'Escape' && this.open && !this.hasPriorEscapeHandler()) {
        this.$emit('close');
      }
    },
    onRpmKeyCreated(hideForm) {
      hideForm();
      this.$apollo.queries.rpmSigningKeys.refetch().catch(() => {
        this.rpmSigningKeys = null;
      });
    },
  },
};
</script>

<template>
  <mounting-portal v-if="open" mount-to="#contextual-panel-portal" append>
    <dynamic-panel
      ref="panel"
      role="region"
      :aria-labelledby="headingId"
      tabindex="-1"
      data-testid="signing-keys-panel"
      @close="$emit('close')"
    >
      <template #header>
        <h2 :id="headingId" class="panel-header-inner-text gl-m-0">
          {{ s__('ArtifactRegistry|Signing keys') }}
        </h2>
      </template>

      <div class="gl-my-5 gl-flex gl-flex-col gl-gap-5">
        <p class="gl-mb-0" data-testid="signing-keys-description">
          {{
            s__(
              'ArtifactRegistry|Hosted RPM repositories sign their metadata with a signing key. New hosted RPM repositories use the default key.',
            )
          }}
        </p>

        <gl-alert
          v-if="isRpmUnavailable"
          variant="danger"
          :dismissible="false"
          data-testid="signing-keys-error"
        >
          {{ s__('ArtifactRegistry|Signing keys could not be loaded. Please try again.') }}
        </gl-alert>

        <signing-keys-card
          v-else
          :title="s__('ArtifactRegistry|RPM')"
          :caption="s__('ArtifactRegistry|RPM signing keys')"
          :empty-text="
            s__(
              'ArtifactRegistry|There are no RPM signing keys yet. Hosted RPM repositories need a signing key.',
            )
          "
          :signing-keys="rpmSigningKeys"
          :is-loading="isLoadingRpm"
          :pagination-disabled="isFetchingRpm"
          :can-add="canAddKeys"
          @prev="pageCursor = { before: $event }"
          @next="pageCursor = { after: $event }"
        >
          <template #form="{ hideForm }">
            <rpm-signing-key-form @created="onRpmKeyCreated(hideForm)" @cancel="hideForm" />
          </template>
        </signing-keys-card>
      </div>
    </dynamic-panel>
  </mounting-portal>
</template>
