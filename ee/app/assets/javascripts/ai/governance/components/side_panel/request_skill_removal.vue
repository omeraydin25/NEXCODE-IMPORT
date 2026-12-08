<script>
import { GlAlert, GlButton, GlLink, GlModal, GlSprintf } from '@gitlab/ui';
import { __, s__, sprintf } from '~/locale';
import { slugify } from '~/lib/utils/text_utility';
import { joinPaths } from '~/lib/utils/url_utility';
import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import createMergeRequestMutation from '~/graphql_shared/mutations/create_merge_request.mutation.graphql';
import getSkillFilesQuery from 'ee/ai/governance/graphql/queries/get_skill_files.query.graphql';
import deleteSkillFilesMutation from 'ee/ai/governance/graphql/mutations/delete_skill_files.mutation.graphql';
import linkSkillRemovalMutation from 'ee/ai/governance/graphql/mutations/link_skill_removal.mutation.graphql';
import deleteSkillRemovalBranchMutation from 'ee/ai/governance/graphql/mutations/delete_skill_removal_branch.mutation.graphql';

// Removal merge requests come from branches with this prefix, so a reload can tell them from other fixes.
export const REMOVAL_BRANCH_PREFIX = 'skillguard-remove-';
const SKILL_FILE_NAME = 'skill.md';
const SKILLS_DIRECTORY = 'skills';

const singleLine = (value) =>
  String(value ?? '')
    // eslint-disable-next-line no-control-regex
    .replace(/[\u0000-\u001f\u007f\s]+/g, ' ')
    .trim();

export default {
  name: 'RequestSkillRemoval',
  components: {
    GlAlert,
    GlButton,
    GlLink,
    GlModal,
    GlSprintf,
  },
  props: {
    skill: {
      type: Object,
      required: true,
    },
  },
  emits: ['requested'],
  data() {
    return {
      confirming: false,
      requesting: false,
      error: null,
      created: null,
      linkFailed: false,
    };
  },
  computed: {
    project() {
      return this.skill.project;
    },
    file() {
      return this.skill.location?.file || '';
    },
    defaultBranch() {
      return this.project?.repository?.rootRef || '';
    },
    // The path comes from the scan report: refuse anything that could reach outside the repository tree.
    hasSafePath() {
      return (
        Boolean(this.file) &&
        !this.file.startsWith('/') &&
        this.file.split('/').every((part) => part && part !== '.' && part !== '..')
      );
    },
    // A skill is its folder, as in `.claude/skills/<name>/SKILL.md`: the scripts beside SKILL.md are often
    // what is risky. Any other file is removed on its own.
    removalPath() {
      const parts = this.file.split('/');
      const isSkillFile =
        parts.length >= 3 &&
        parts.at(-1).toLowerCase() === SKILL_FILE_NAME &&
        parts.at(-3) === SKILLS_DIRECTORY;

      return isSkillFile ? parts.slice(0, -1).join('/') : this.file;
    },
    // The name and path come from the repository. The title and commit message get the slug only, and the
    // description neither, so they cannot add quick actions, mentions or closing references like `Closes #1`.
    skillSlug() {
      return slugify(singleLine(this.skill.title)) || SKILLS_DIRECTORY;
    },
    removesFolder() {
      return this.removalPath !== this.file;
    },
    canRequest() {
      const permissions = this.project?.userPermissions;

      return Boolean(
        this.hasSafePath &&
        this.defaultBranch &&
        permissions?.pushCode &&
        permissions?.createMergeRequestIn,
      );
    },
    openRemoval() {
      if (this.created) return this.created;

      const mergeRequest = this.skill.latestNonClosedMergeRequest;
      return mergeRequest?.sourceBranch?.startsWith(REMOVAL_BRANCH_PREFIX) ? mergeRequest : null;
    },
    title() {
      return sprintf(
        s__('AiGovernance|Remove the %{skill} skill flagged by SkillGuard'),
        { skill: this.skillSlug },
        false,
      );
    },
    description() {
      // The path already carries any relative URL root, so it joins the origin rather than gitlab_url.
      const link = sprintf(
        s__('AiGovernance|Vulnerability: %{url}'),
        { url: new URL(this.skill.vulnerabilityPath, window.location.origin).href },
        false,
      );

      return `${s__('AiGovernance|SkillGuard flagged this skill. This merge request deletes its files.')}\n\n${link}`;
    },
    isRemoved() {
      return this.openRemoval?.state === 'merged';
    },
    requestedMessage() {
      const message = this.isRemoved
        ? s__(
            'AiGovernance|Merge request %{linkStart}!%{iid}%{linkEnd} removed this skill from the default branch.',
          )
        : s__(
            'AiGovernance|Merge request %{linkStart}!%{iid}%{linkEnd} deletes this skill. The skill stays in the repository until it merges.',
          );

      return sprintf(message, { iid: this.openRemoval.iid }, false);
    },
    errorMessage() {
      return sprintf(
        s__('AiGovernance|The removal was not requested: %{error}'),
        { error: this.error },
        false,
      );
    },
    modalPrimary() {
      return {
        text: s__('AiGovernance|Request removal'),
        attributes: { variant: 'danger' },
      };
    },
    modalCancel() {
      return { text: __('Cancel') };
    },
  },
  methods: {
    async skillFiles() {
      if (!this.removesFolder) return [this.file];

      const { data } = await this.$apollo.query({
        query: getSkillFilesQuery,
        variables: {
          fullPath: this.project.fullPath,
          path: this.removalPath,
          ref: this.defaultBranch,
        },
        fetchPolicy: 'network-only',
      });
      const blobs = data?.project?.repository?.tree?.blobs;

      if (blobs?.pageInfo?.hasNextPage) {
        throw new Error(s__('AiGovernance|This skill has too many files to remove from here.'));
      }

      const paths = (blobs?.nodes || []).map(({ path }) => path);
      if (paths.some((path) => !path.startsWith(`${this.removalPath}/`))) {
        throw new Error(s__('AiGovernance|The skill folder listed files outside it.'));
      }
      if (!paths.length) {
        throw new Error(s__('AiGovernance|The skill files are no longer on the default branch.'));
      }

      return paths;
    },
    async mutate(mutation, variables, payloadKey) {
      const { data } = await this.$apollo.mutate({ mutation, variables });
      const payload = data?.[payloadKey];

      if (payload?.errors?.length) throw new Error(payload.errors.join(' '));

      return payload;
    },
    async requestRemoval() {
      if (this.requesting) return;

      this.requesting = true;
      this.error = null;
      this.linkFailed = false;
      const branch = `${REMOVAL_BRANCH_PREFIX}${getIdFromGraphQLId(this.skill.id)}-${Date.now().toString(36)}`;
      let committed = false;

      try {
        const files = await this.skillFiles();

        await this.mutate(
          deleteSkillFilesMutation,
          {
            projectPath: this.project.fullPath,
            branch,
            startBranch: this.defaultBranch,
            message: this.title,
            actions: files.map((filePath) => ({ action: 'DELETE', filePath })),
          },
          'commitCreate',
        );
        committed = true;

        const { mergeRequest } = await this.mutate(
          createMergeRequestMutation,
          {
            input: {
              projectPath: this.project.fullPath,
              title: this.title,
              description: this.description,
              sourceBranch: branch,
              targetBranch: this.defaultBranch,
              removeSourceBranch: true,
            },
          },
          'mergeRequestCreate',
        );

        this.created = {
          iid: mergeRequest.iid,
          state: 'opened',
          webPath: joinPaths(this.project.webPath, '-/merge_requests', mergeRequest.iid),
        };

        // The link is how the vulnerability lists the merge request and how a reload finds it.
        // The removal stands without it, so a failed link is shown, not thrown.
        try {
          await this.mutate(
            linkSkillRemovalMutation,
            { vulnerabilityId: this.skill.id, mergeRequestId: mergeRequest.id },
            'vulnerabilityLinkMergeRequest',
          );
        } catch {
          this.linkFailed = true;
        }

        this.$emit('requested');
      } catch (error) {
        this.error = error.message || s__('AiGovernance|Something went wrong. Try again.');
        // Without a merge request the branch is only clutter, and a retry makes another.
        if (committed) {
          await this.$apollo
            .mutate({
              mutation: deleteSkillRemovalBranchMutation,
              variables: { projectPath: this.project.fullPath, name: branch },
            })
            .catch(() => {});
        }
      } finally {
        this.requesting = false;
      }
    },
  },
};
</script>

<template>
  <div>
    <gl-alert
      v-if="openRemoval"
      :variant="isRemoved ? 'success' : 'warning'"
      :dismissible="false"
      :title="isRemoved ? s__('AiGovernance|Skill removed') : s__('AiGovernance|Removal requested')"
      data-testid="skill-removal-requested"
    >
      <gl-sprintf :message="requestedMessage">
        <template #link="{ content }">
          <gl-link :href="openRemoval.webPath" data-testid="skill-removal-link">{{
            content
          }}</gl-link>
        </template>
      </gl-sprintf>
      <p v-if="linkFailed" class="gl-mb-0 gl-mt-2" data-testid="skill-removal-not-linked">
        {{
          s__(
            'AiGovernance|It could not be linked to this vulnerability, so this panel will not show it after a reload.',
          )
        }}
      </p>
    </gl-alert>

    <template v-else-if="canRequest">
      <gl-button
        variant="confirm"
        icon="merge-request"
        :loading="requesting"
        data-testid="skill-request-removal"
        @click="confirming = true"
        >{{ s__('AiGovernance|Request removal') }}</gl-button
      >

      <gl-modal
        v-model="confirming"
        modal-id="request-skill-removal"
        :title="s__('AiGovernance|Request removal of this skill?')"
        :action-primary="modalPrimary"
        :action-cancel="modalCancel"
        data-testid="skill-removal-modal"
        @primary="requestRemoval"
      >
        <gl-sprintf
          :message="
            s__(
              'AiGovernance|This opens a merge request in %{project} that deletes %{path} from %{branch}. The skill stays in the repository until the merge request merges.',
            )
          "
        >
          <template #project>
            <strong>{{ project.name }}</strong>
          </template>
          <template #path>
            <code>{{ removalPath }}</code>
          </template>
          <template #branch>
            <code>{{ defaultBranch }}</code>
          </template>
        </gl-sprintf>
      </gl-modal>
    </template>

    <gl-alert
      v-if="error"
      class="gl-mt-3"
      variant="danger"
      :dismissible="false"
      data-testid="skill-removal-error"
    >
      {{ errorMessage }}
    </gl-alert>
  </div>
</template>
