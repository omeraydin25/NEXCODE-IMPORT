<script>
import {
  GlAlert,
  GlFormRadio,
  GlFormRadioGroup,
  GlLoadingIcon,
  GlModal,
  GlSprintf,
} from '@gitlab/ui';
import { __, n__, s__, sprintf } from '~/locale';
import bulkRevokeRoles from '../graphql/mutations/bulk_revoke_roles.mutation.graphql';
import getMemberRepositoryGrants from '../graphql/queries/get_member_repository_grants.query.graphql';

const REMOVAL_SCOPE_DIRECT_AND_INHERITED = 'direct_and_inherited';
const REMOVAL_SCOPE_INHERITED_ONLY = 'inherited_only';
// The repository grants lookup returns at most 100 per page.
const GRANTS_PAGE_SIZE = 100;
// Matches the bulk revoke limit (Types::BaseArgument::MAX_ARRAY_SIZE), which counts the namespace too.
const MAX_REVOCATIONS = 1000;

export default {
  name: 'OrganizationAccessRemoveMemberModal',
  components: {
    GlAlert,
    GlFormRadio,
    GlFormRadioGroup,
    GlLoadingIcon,
    GlModal,
    GlSprintf,
  },
  props: {
    resource: {
      type: Object,
      required: true,
    },
    // UUID of the Artifact Registry namespace the member's inherited role is on.
    resourceId: {
      type: String,
      required: true,
    },
    member: {
      type: Object,
      required: false,
      default: null,
    },
  },
  emits: ['close', 'remove'],
  data() {
    return {
      removalScope: null,
      repositoryIds: [],
      isLoadingGrants: false,
      hasGrantsError: false,
      hasTooManyGrants: false,
      isRemoving: false,
      errorMessage: null,
    };
  },
  computed: {
    directRepositoryCount() {
      return this.repositoryIds.length;
    },
    hasDirectAccess() {
      return this.directRepositoryCount > 0;
    },
    directAccessMessage() {
      return sprintf(
        n__(
          'OrganizationAccess|This user has direct access to %{strongStart}%{count} repository%{strongEnd}.',
          'OrganizationAccess|This user has direct access to %{strongStart}%{count} repositories%{strongEnd}.',
          this.directRepositoryCount,
        ),
        { count: this.directRepositoryCount },
      );
    },
    inheritedOnlyHelp() {
      return sprintf(
        n__(
          'OrganizationAccess|User keeps direct access to %{count} repository',
          'OrganizationAccess|User keeps direct access to %{count} repositories',
          this.directRepositoryCount,
        ),
        { count: this.directRepositoryCount },
      );
    },
    actionPrimary() {
      return {
        text: s__('OrganizationAccess|Remove member'),
        attributes: {
          variant: 'danger',
          disabled: this.isLoadingGrants || (this.hasDirectAccess && !this.removalScope),
          loading: this.isRemoving,
        },
      };
    },
    actionCancel() {
      return { text: __('Cancel'), attributes: { disabled: this.isRemoving } };
    },
  },
  watch: {
    member: {
      immediate: true,
      handler(member, previous) {
        if (member?.assignee.id === previous?.assignee.id) return;

        this.removalScope = null;
        this.repositoryIds = [];
        this.hasGrantsError = false;
        this.hasTooManyGrants = false;
        this.errorMessage = null;
        if (member) this.loadRepositoryGrants(member);
      },
    },
  },
  methods: {
    isCurrentMember({ assignee }) {
      return this.member?.assignee.id === assignee.id;
    },
    async loadRepositoryGrants(member) {
      this.isLoadingGrants = true;

      try {
        const ids = [];
        let after = null;

        do {
          // eslint-disable-next-line no-await-in-loop
          const { data } = await this.$apollo.query({
            query: getMemberRepositoryGrants,
            variables: { assigneeId: member.assignee.id, first: GRANTS_PAGE_SIZE, after },
            // Kept out of the cache so the members list never merges these rows.
            fetchPolicy: 'no-cache',
          });
          const { nodes = [], pageInfo } = data?.artifactRegistryRoleAssignments ?? {};

          ids.push(...nodes.map(({ resourceId }) => resourceId));
          after = pageInfo?.hasNextPage ? pageInfo.endCursor : null;
        } while (after && this.isCurrentMember(member));

        // Ignore a lookup for a member the modal has moved on from.
        if (!this.isCurrentMember(member)) return;

        const uniqueIds = [...new Set(ids)];
        if (uniqueIds.length >= MAX_REVOCATIONS) {
          this.hasTooManyGrants = true;
        } else {
          this.repositoryIds = uniqueIds;
        }
      } catch {
        if (this.isCurrentMember(member)) this.hasGrantsError = true;
      } finally {
        if (this.isCurrentMember(member)) this.isLoadingGrants = false;
      }
    },
    revocations() {
      const assigneeId = this.member.assignee.id;
      const resourceIds = [this.resourceId];

      if (this.removalScope === REMOVAL_SCOPE_DIRECT_AND_INHERITED) {
        resourceIds.push(...this.repositoryIds);
      }

      return resourceIds.map((resourceId) => ({ assigneeId, resourceId }));
    },
    async onPrimary(event) {
      // Stay open until the revoke succeeds, so an error can be shown here.
      event.preventDefault();
      if (this.isRemoving) return;
      this.isRemoving = true;
      this.errorMessage = null;

      const { member, removalScope } = this;

      try {
        const { data } = await this.$apollo.mutate({
          mutation: bulkRevokeRoles,
          variables: { revocations: this.revocations() },
        });
        const [error] = data?.artifactRegistryRoleBulkRevoke?.errors ?? [];

        if (error) {
          this.errorMessage = error;
          return;
        }

        this.$emit('remove', { member, removalScope });
      } catch {
        this.errorMessage = s__('OrganizationAccess|The member could not be removed. Try again.');
      } finally {
        this.isRemoving = false;
      }
    },
    // Closing mid-request would hide an error from a revoke that may still fail.
    onHide(event) {
      if (this.isRemoving) event.preventDefault();
    },
  },
  modalId: 'organization-access-remove-member-modal',
  REMOVAL_SCOPE_DIRECT_AND_INHERITED,
  REMOVAL_SCOPE_INHERITED_ONLY,
};
</script>

<template>
  <gl-modal
    :modal-id="$options.modalId"
    :visible="Boolean(member)"
    :title="s__('OrganizationAccess|Remove member')"
    :action-primary="actionPrimary"
    :action-cancel="actionCancel"
    @primary="onPrimary"
    @hide="onHide"
    @hidden="$emit('close')"
  >
    <template v-if="member">
      <gl-alert
        v-if="errorMessage"
        variant="danger"
        :dismissible="false"
        class="gl-mb-5"
        data-testid="remove-error"
      >
        {{ errorMessage }}
      </gl-alert>
      <p class="last:gl-mb-0">
        <gl-sprintf
          :message="
            s__('OrganizationAccess|Are you sure you want to remove %{name} from %{resource}?')
          "
        >
          <template #name>
            <strong>{{ member.assignee.name }}</strong>
          </template>
          <template #resource>{{ resource.label }}</template>
        </gl-sprintf>
      </p>
      <gl-loading-icon v-if="isLoadingGrants" size="sm" data-testid="grants-loading" />
      <gl-alert
        v-if="hasGrantsError"
        variant="warning"
        :dismissible="false"
        data-testid="grants-error"
      >
        {{
          s__(
            "OrganizationAccess|This user's direct repository access could not be checked. Only their inherited access will be removed.",
          )
        }}
      </gl-alert>
      <gl-alert
        v-if="hasTooManyGrants"
        variant="warning"
        :dismissible="false"
        data-testid="too-many-grants"
      >
        {{
          s__(
            'OrganizationAccess|This user has direct access to too many repositories to remove at once. Only their inherited access will be removed.',
          )
        }}
      </gl-alert>
      <template v-if="hasDirectAccess">
        <p data-testid="direct-access-message">
          <gl-sprintf :message="directAccessMessage">
            <template #strong="{ content }">
              <strong>{{ content }}</strong>
            </template>
          </gl-sprintf>
        </p>
        <gl-form-radio-group
          v-model="removalScope"
          :aria-label="s__('OrganizationAccess|Choose which access to remove')"
        >
          <gl-form-radio :value="$options.REMOVAL_SCOPE_DIRECT_AND_INHERITED">
            {{ s__('OrganizationAccess|Remove direct and inherited access') }}
            <template #help>
              <gl-sprintf
                :message="
                  s__('OrganizationAccess|User access is removed everywhere in %{resource}')
                "
              >
                <template #resource>{{ resource.label }}</template>
              </gl-sprintf>
            </template>
          </gl-form-radio>
          <gl-form-radio :value="$options.REMOVAL_SCOPE_INHERITED_ONLY">
            {{ s__('OrganizationAccess|Remove only inherited access') }}
            <template #help>{{ inheritedOnlyHelp }}</template>
          </gl-form-radio>
        </gl-form-radio-group>
      </template>
    </template>
  </gl-modal>
</template>
