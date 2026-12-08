<script>
import { isEmpty, isEqual } from 'lodash-es';
import { markRaw } from 'vue';
import { stringify } from 'yaml';
import {
  GlAlert,
  GlForm,
  GlButton,
  GlButtonGroup,
  GlCollapsibleListbox,
  GlFormGroup,
  GlFormInput,
  GlFormSelect,
  GlDisclosureDropdown,
  GlModal,
  GlFormTextarea,
  GlToggle,
  GlToastMixin,
  GlLoadingIcon,
} from '@gitlab/ui';
import produce from 'immer';
import { clearDraft, getDraft, updateDraft, getLockVersion } from '~/lib/utils/autosave';
import csrf from '~/lib/utils/csrf';
import { getParameterByName, isSameOriginUrl, isValidURL, visitUrl } from '~/lib/utils/url_utility';
import { __, s__, sprintf } from '~/locale';
import Tracking from '~/tracking';
import glFeatureFlagsMixin from '~/vue_shared/mixins/gl_feature_flags_mixin';
import MarkdownEditor from '~/vue_shared/components/markdown/markdown_editor.vue';
import { trackSavedUsingEditor } from '~/vue_shared/components/markdown/tracking';
import { getInitialEditingMode } from '~/vue_shared/components/markdown/utils';
import { EDITING_MODE_CONTENT_EDITOR } from '~/vue_shared/constants';
import {
  ActionCableProvider,
  STALL_REASON_PAYLOAD_TOO_LARGE,
  STALL_REASON_SESSION_INVALIDATED,
  STALL_REASON_LOOKUP_FAILED,
  SAVE_REJECTION_BUSY,
} from '~/collaborative_editing';
import { confirmAction } from '~/lib/utils/confirm_via_gl_modal/confirm_action';
import { copyToClipboard } from '~/lib/utils/copy_to_clipboard';
import CollaboratorsIndicator from '~/collaborative_editing/components/collaborators_indicator.vue';
import { formatDate } from '~/lib/utils/datetime/date_format_utility';
import * as Sentry from '~/sentry/sentry_browser_wrapper';
import PanelActionsPortal from '~/vue_shared/components/panel_actions_portal.vue';
import {
  WIKI_CONTENT_EDITOR_TRACKING_LABEL,
  WIKI_FORMAT_LABEL,
  WIKI_FORMAT_UPDATED_ACTION,
  CONTENT_EDITOR_LOADED_ACTION,
  WIKI_TEMPLATES_DIR,
  BACK_URL_PARAM,
} from '../constants';
import {
  DRAFT_FIELDS,
  isTemplate as isTemplateUrl,
  getUpstreamTitle,
  draftMatchesPage,
  clearDraftsAt,
} from '../utils';
import getAutoCommitMessagePreference from '../graphql/auto_commit_message_preference.query.graphql';
import updateAutoCommitMessagePreference from '../graphql/update_auto_commit_message_preference.mutation.graphql';
import WikiTemplate from './wiki_template.vue';
import DeleteWikiModal from './delete_wiki_modal.vue';

const trackingMixin = Tracking.mixin({
  label: WIKI_CONTENT_EDITOR_TRACKING_LABEL,
});

const SAVE_MESSAGE = {
  AUTO: 'AUTO',
  CUSTOM: 'CUSTOM',
};

const CONFLICT = {
  NONE: 'none',
  // The save failed, but there is no stored draft (the restore version modal, or no localStorage).
  NOT_SAVED: 'notSaved',
  DRAFT: 'draft',
};

const AUTO_GENERATED_PATH_DATE_FORMAT = 'yyyymmddHHMMss';

// The backend reads front matter as YAML 1.1, where unquoted `on`, `yes` or `1:30` are not
// strings, and it refuses aliases.
const FRONT_MATTER_YAML_OPTIONS = {
  version: '1.1',
  singleQuote: true,
  aliasDuplicateObjects: false,
};

function getPagePath(pageInfo) {
  return pageInfo.persisted ? pageInfo.path : pageInfo.createPath;
}

const autosaveKey = (pageInfo, field) => `${getPagePath(pageInfo)}/${field}`;
const readLocalDraft = (pageInfo, strict = false) =>
  DRAFT_FIELDS.map((field) => {
    const key = autosaveKey(pageInfo, field);
    return {
      field,
      value: getDraft(key, { throwOnError: strict }),
      version: getLockVersion(key, { throwOnError: strict }),
    };
  });
const isDraftStale = (pageInfo) => {
  if (!pageInfo.persisted) return false;
  const version = getLockVersion(autosaveKey(pageInfo, 'title'));
  return Boolean(version && version !== pageInfo.lastCommitSha);
};

const titleAutosaveKey = (pageInfo) => autosaveKey(pageInfo, 'title');
const formatAutosaveKey = (pageInfo) => autosaveKey(pageInfo, 'format');
const contentAutosaveKey = (pageInfo) => autosaveKey(pageInfo, 'content');
const commitAutosaveKey = (pageInfo) => autosaveKey(pageInfo, 'commit');
const recoveryAutosaveKey = (pageInfo) => autosaveKey(pageInfo, 'collaboration');

const getTitle = (pageInfo, frontMatter) =>
  getDraft(titleAutosaveKey(pageInfo)) || getUpstreamTitle(pageInfo, frontMatter);

const getFormat = (pageInfo) =>
  getDraft(formatAutosaveKey(pageInfo)) || pageInfo.format || 'markdown';
const getContent = (pageInfo) => getDraft(contentAutosaveKey(pageInfo)) ?? pageInfo.content ?? '';
const getCommitMessage = (pageInfo) =>
  getDraft(commitAutosaveKey(pageInfo)) || pageInfo.commitMessage || '';
const getIsFormDirty = (pageInfo) => Boolean(getDraft(titleAutosaveKey(pageInfo)));

export default {
  name: 'WikiForm',
  i18n: {
    title: {
      label: s__('WikiPage|Title'),
      placeholder: s__('WikiPage|Page title'),
      templatePlaceholder: s__('WikiPage|Template title'),
      newPagePlaceholder: s__('WikiPage|{Give this page a title}'),
      defaultTitle: __('Untitled'),
    },
    path: {
      label: s__('WikiPage|Path'),
      placeholder: s__('WikiPage|Page path'),
      description: s__(
        'WikiPage|The path where your page is located. Use "/" to create nested pages.',
      ),
      generateFromTitle: s__('WikiPage|Generate path from title'),
      generateFromTitleHelp: s__(
        'WikiPage|Automatically updates the path when you change the title.',
      ),
      templateTitleHelp: s__(
        'WikiPage|For templates, the path is generated from the title and cannot be edited.',
      ),
      restorePagePath: s__('WikiPage|Convert back to page'),
    },
    format: {
      label: s__('WikiPage|Format'),
    },
    template: {
      label: __('Template'),
      collaborating: s__(
        'WikiPage|Templates cannot be applied while others are editing this page.',
      ),
    },
    content: {
      label: s__('WikiPage|Content'),
      placeholder: s__('WikiPage|Write your content or drag files here…'),
    },
    commitMessage: {
      label: s__('WikiPage|Commit message'),
      value: {
        existingPage: s__('WikiPage|Update %{pageTitle}'),
        newPage: s__('WikiPage|Create %{pageTitle}'),
        existingTemplate: s__('WikiPage|Update template %{pageTitle}'),
        newTemplatePage: s__('WikiPage|Create template %{pageTitle}'),
      },
    },
    submitButton: {
      existingPage: s__('WikiPage|Save changes'),
      newPage: s__('WikiPage|Create page'),
      newSidebar: s__('WikiPage|Create sidebar'),
      newTemplate: s__('WikiPage|Create template'),
      existingTemplate: s__('WikiPage|Save template'),
    },
    cancel: s__('WikiPage|Cancel'),
    leaveEditing: s__('WikiPage|Leave editing'),
    viewPageHistory: s__('WikiPage|View page history'),
  },
  components: {
    GlAlert,
    GlForm,
    GlFormGroup,
    GlFormInput,
    GlFormSelect,
    GlButton,
    MarkdownEditor,
    WikiTemplate,
    DeleteWikiModal,
    PanelActionsPortal,
    GlButtonGroup,
    GlCollapsibleListbox,
    GlModal,
    GlFormTextarea,
    GlDisclosureDropdown,
    GlToggle,
    CollaboratorsIndicator,
    GlLoadingIcon,
  },
  mixins: [trackingMixin, glFeatureFlagsMixin(), GlToastMixin],
  inject: ['formatOptions', 'pageInfo', 'drawioUrl', 'templates', 'wikiUrl', 'historyUrl'],
  props: {
    // The last save failed because someone else edited the page.
    pageChanged: {
      type: Boolean,
      required: false,
      default: false,
    },
  },
  emits: ['is-editing'],
  saveOptions: [
    {
      text: s__('WikiPage|Save changes directly'),
      description: s__('WikiPage|Uses the default commit message'),
      value: SAVE_MESSAGE.AUTO,
    },
    {
      text: s__('WikiPage|Save changes with message'),
      description: s__('WikiPage|Review and write a commit message'),
      value: SAVE_MESSAGE.CUSTOM,
    },
  ],
  data() {
    const path = window.location.href.includes('random_title=true') ? '' : this.pageInfo.slug;
    const hasStaleDraft =
      isDraftStale(this.pageInfo) && !draftMatchesPage(getPagePath(this.pageInfo), this.pageInfo);
    const needsLocalDraftConsent =
      !draftMatchesPage(getPagePath(this.pageInfo), this.pageInfo) &&
      this.glFeatures.wikiCollaborativeEditing &&
      this.pageInfo.collaborativeEditingEligible &&
      this.pageInfo.persisted &&
      (getFormat(this.pageInfo) === 'markdown' || this.pageInfo.format === 'markdown');
    const initialTitle = getTitle(this.pageInfo, this.pageInfo.frontMatter);
    const title = window.location.href.includes('random_title=true') ? '' : initialTitle;
    let conflict = CONFLICT.NONE;
    if (hasStaleDraft) conflict = CONFLICT.DRAFT;
    else if (this.pageChanged) conflict = CONFLICT.NOT_SAVED;
    return {
      title,
      pageTitle: title.replace('templates/', ''),
      format: needsLocalDraftConsent
        ? this.pageInfo.format || 'markdown'
        : getFormat(this.pageInfo),
      path,
      frontMatter: { ...this.pageInfo.frontMatter },
      content:
        !needsLocalDraftConsent &&
        this.glFeatures.wikiCollaborativeEditing &&
        this.pageInfo.collaborativeEditingEligible &&
        this.pageInfo.persisted &&
        getFormat(this.pageInfo) === 'markdown'
          ? this.pageInfo.content || ''
          : getContent(this.pageInfo),
      commitMessage: getCommitMessage(this.pageInfo),
      isContentEditorActive: false,
      isFormDirty: getIsFormDirty(this.pageInfo),
      formFieldProps: {
        placeholder: this.$options.i18n.content.placeholder,
        'aria-label': this.$options.i18n.content.label,
        id: 'wiki_content',
        class: 'note-textarea',
      },
      shouldGeneratePathFromTitle:
        (!this.pageInfo.persisted &&
          (!path.startsWith(`${WIKI_TEMPLATES_DIR}/`) || path.endsWith('{new_page_title}'))) ||
        this.isAutoGeneratedPath(path),
      initialPath: path,
      placeholderActive: false,
      placeholderText: this.$options.i18n.title.newPagePlaceholder,
      parentPath: '',
      useAutoCommitMessage: false,
      savingPreference: false,
      commitMessageModalOpen: false,
      localDraft: needsLocalDraftConsent ? readLocalDraft(this.pageInfo) : null,
      checkingLocalDraft: false,
      resumeProvider: null,
      joinAfterDiscard: getInitialEditingMode() === EDITING_MODE_CONTENT_EDITOR,
      isTemplateUrl: isTemplateUrl(),
      isSubmitting: false,
      submission: null,
      collaborationVersion: this.pageInfo.lastCommitSha,
      collaborationProvider: null,
      draftAtJoin: null,
      hasCollaborated: false,
      hasLeftEditing: false,
      collaborationStallReason: null,
      plainTextStartContent: this.pageInfo.content || '',
      conflict,
      // The user's version while their version is on screen, otherwise null.
      shelf: null,
      plainTextHoldsUnsynchronizedEdits: false,
    };
  },
  apollo: {
    useAutoCommitMessage: {
      query: getAutoCommitMessagePreference,
      update: (data) => {
        return data.currentUser?.userPreferences?.wikiUseAutoCommitMessage ?? false;
      },
    },
  },
  computed: {
    localDraftContent() {
      return this.localDraft.find(({ field }) => field === 'content').value ?? this.content;
    },
    isCollaborating() {
      return Boolean(this.collaborationProvider);
    },
    isCollaborationStalled() {
      return Boolean(this.collaborationStallReason);
    },
    isCollaborationInvalidated() {
      return [STALL_REASON_SESSION_INVALIDATED, STALL_REASON_LOOKUP_FAILED].includes(
        this.collaborationStallReason,
      );
    },
    collaborationAlert() {
      if (!this.isCollaborationStalled) return null;

      const messages = {
        [STALL_REASON_PAYLOAD_TOO_LARGE]: s__(
          'WikiPage|Your changes are too large to synchronize with other editors, so you cannot save them. Copy the page content to keep your work, then switch to the plain text editor to save it.',
        ),
        [STALL_REASON_SESSION_INVALIDATED]: s__(
          'WikiPage|This collaborative session has ended because the page changed or the session expired, so you cannot save in rich text or plain text. Copy the page content, reload the page, and reconcile your changes with the latest version.',
        ),
        [STALL_REASON_LOOKUP_FAILED]: s__(
          'WikiPage|GitLab temporarily cannot verify the latest page version, so this collaborative session cannot continue. Copy the page content, reload the page, and reconcile your changes with the latest version.',
        ),
      };
      const tooLarge = this.collaborationStallReason === STALL_REASON_PAYLOAD_TOO_LARGE;

      return {
        variant: tooLarge || this.isCollaborationInvalidated ? 'danger' : 'warning',
        message:
          messages[this.collaborationStallReason] ??
          s__(
            'WikiPage|Your recent changes are not synchronized with other editors, so you cannot save them. GitLab keeps trying to synchronize them. Copy the page content to keep your work.',
          ),
        primaryButtonText: s__('WikiPage|Copy page content'),
        primaryAction: this.copyContent,
      };
    },
    templateDescription() {
      return this.isCollaborating ? this.$options.i18n.template.collaborating : null;
    },
    isTemplatePath() {
      return this.path.startsWith(`${WIKI_TEMPLATES_DIR}/`);
    },
    isTemplateByPathOnly() {
      return this.isTemplatePath && !this.isTemplateUrl;
    },
    isTemplate() {
      return this.isTemplateUrl || this.isTemplatePath;
    },
    titlePlaceholder() {
      return this.isTemplate
        ? this.$options.i18n.title.templatePlaceholder
        : this.$options.i18n.title.placeholder;
    },
    autocompleteDataSources() {
      return gl.GfmAutoComplete?.dataSources;
    },
    csrfToken() {
      return csrf.token;
    },
    formAction() {
      return getPagePath(this.pageInfo);
    },
    commitMessageI18n() {
      if (this.pageInfo.persisted) {
        if (this.isTemplate) return this.$options.i18n.commitMessage.value.existingTemplate;
        return this.$options.i18n.commitMessage.value.existingPage;
      }
      if (this.isTemplate) return this.$options.i18n.commitMessage.value.newTemplatePage;
      return this.$options.i18n.commitMessage.value.newPage;
    },
    submitButtonText() {
      if (this.isTemplate) {
        return this.pageInfo.persisted
          ? this.$options.i18n.submitButton.existingTemplate
          : this.$options.i18n.submitButton.newTemplate;
      }

      let buttonText = this.pageInfo.persisted
        ? this.$options.i18n.submitButton.existingPage
        : this.$options.i18n.submitButton.newPage;

      buttonText =
        this.isCustomSidebar && !this.pageInfo.persisted
          ? this.$options.i18n.submitButton.newSidebar
          : buttonText;

      return buttonText;
    },
    isMarkdownFormat() {
      return this.format === 'markdown';
    },
    drawioEnabled() {
      return typeof this.drawioUrl === 'string' && this.drawioUrl.length > 0;
    },
    isCustomSidebar() {
      return this.wikiUrl.endsWith('_sidebar');
    },
    sidebarTitle() {
      return this.pageInfo.persisted ? s__('Wiki|Edit Sidebar') : s__('Wiki|Create custom sidebar');
    },
    rawContent() {
      return this.serializeContent(this.content);
    },
    messageModalAction() {
      return {
        primary: {
          text: this.submitButtonText,
          attributes: {
            variant: 'confirm',
            'data-testid': 'wiki-confirm-message',
            disabled: this.isCollaborationStalled,
          },
        },
        cancel: { text: this.$options.i18n.cancel },
      };
    },
    isEditingBlocked() {
      return this.viewingTheirVersion || this.localDraft !== null;
    },
    saveMessageMode() {
      return this.useAutoCommitMessage ? SAVE_MESSAGE.AUTO : SAVE_MESSAGE.CUSTOM;
    },
    collaborativeEditingEnabled() {
      return Boolean(
        this.glFeatures.wikiCollaborativeEditing &&
        this.pageInfo.collaborativeEditingEligible &&
        this.isMarkdownFormat &&
        this.pageInfo.persisted,
      );
    },
    viewingTheirVersion() {
      return this.shelf !== null;
    },
    staleAlert() {
      if (this.conflict === CONFLICT.NONE) return null;
      if (this.conflict === CONFLICT.NOT_SAVED) {
        // Nothing was saved, so point to the history to review their edit (or restore again).
        return {
          message: s__(
            'WikiPage|Your changes were not saved because someone else edited this page. Review their changes in the page history before you try again.',
          ),
          variant: 'danger',
          ...(this.historyUrl && {
            primaryButtonText: this.$options.i18n.viewPageHistory,
            primaryButtonLink: this.historyUrl,
          }),
        };
      }
      if (this.viewingTheirVersion) {
        return {
          message: s__(
            'WikiPage|You are viewing the page as saved by someone else (read-only). You have shelved changes.',
          ),
          variant: 'danger',
          primaryButtonText: s__('WikiPage|Edit my version'),
          secondaryButtonText: s__('WikiPage|Discard my changes'),
          primaryAction: this.unshelveChanges,
          secondaryAction: this.discardDraft,
        };
      }
      return {
        message: s__(
          'WikiPage|Someone edited the page the same time you did. Please make sure your changes will not unintentionally remove theirs.',
        ),
        variant: 'danger',
        primaryButtonText: s__('WikiPage|View their version'),
        secondaryButtonText: s__('WikiPage|Discard my changes'),
        primaryAction: this.shelveChanges,
        secondaryAction: this.discardDraft,
      };
    },
  },
  watch: {
    title() {
      this.updateCommitMessage();
    },
    pageTitle() {
      this.title =
        this.isTemplate && !this.pageInfo.persisted
          ? `templates/${this.pageTitle}`
          : this.pageTitle;
      this.onTitleUpdate();
    },
    shouldGeneratePathFromTitle(newValue) {
      if (newValue) {
        this.generatePathFromTitle();
      }
    },
  },
  created() {
    if (getInitialEditingMode() === EDITING_MODE_CONTENT_EDITOR) {
      if (this.localDraft) this.resumeLocalDraft();
      else this.startCollaborativeEditing();
    }
  },
  mounted() {
    this.initializeTitlePlaceholder();

    if (!this.localDraft && isDraftStale(this.pageInfo) && this.conflict !== CONFLICT.DRAFT)
      this.clearDrafts();

    if (!this.commitMessage) this.updateCommitMessage();
    window.addEventListener('beforeunload', this.onPageUnload);
  },
  unmounted() {
    window.removeEventListener('beforeunload', this.onPageUnload);
    this.stopCollaborativeEditing();
    this.resumeProvider?.destroy();
    this.resumeProvider = null;
  },
  methods: {
    async resumeLocalDraft() {
      let provider;
      try {
        const rawRecovery = getDraft(recoveryAutosaveKey(this.pageInfo), { throwOnError: true });
        const recovery = JSON.parse(rawRecovery);
        if (
          !recovery?.state?.sessionId ||
          recovery.state.version !== this.pageInfo.lastCommitSha ||
          !isEqual(recovery.draft, this.localDraft)
        )
          return;

        this.checkingLocalDraft = true;
        provider = this.createCollaborationProvider({
          resume: recovery.state,
          onVersionChange: () => {},
          onStallChange: () => {},
        });
        this.resumeProvider = provider;
        provider.connect();
        const { seed } = await provider.whenSynced;
        if (
          this.resumeProvider !== provider ||
          seed ||
          !provider.containsRecoveryState(recovery.state) ||
          !isEqual(readLocalDraft(this.pageInfo, true), recovery.draft) ||
          getDraft(recoveryAutosaveKey(this.pageInfo), { throwOnError: true }) !== rawRecovery
        )
          return;

        this.draftAtJoin = recovery.draft;
        // Until the rich editor mounts, its markdown fallback must retain the verified snapshot.
        this.content = this.localDraftContent;
        this.conflict = CONFLICT.NONE;
        provider.completeResume({
          onVersionChange: (version) => {
            this.collaborationVersion = version;
          },
          onStallChange: this.onCollaborationStallChange,
        });
        this.collaborationProvider = provider;
        this.hasCollaborated = true;
        this.localDraft = null;
      } catch {
        // An unverified resume must leave the recovery copy behind the consent gate.
      } finally {
        // destroyed() already released a resume that outlived the form.
        if (!provider || this.resumeProvider === provider) {
          if (provider && this.collaborationProvider !== provider) provider.destroy();
          this.resumeProvider = null;
          this.checkingLocalDraft = false;
        }
      }
    },

    onCollaborationStallChange(reason) {
      if (this.isCollaborationInvalidated) return;
      this.collaborationStallReason = reason;
      if (reason) this.commitMessageModalOpen = false;
    },

    createCollaborationProvider(options = {}) {
      return markRaw(
        new ActionCableProvider({
          channel: 'CollaborativeEditing::WikiPageChannel',
          channelParams: {
            container_full_path: this.pageInfo.containerFullPath,
            slug: this.pageInfo.slug,
          },
          version: this.collaborationVersion,
          onVersionChange: (version) => {
            this.collaborationVersion = version;
          },
          onStallChange: this.onCollaborationStallChange,
          ...options,
        }),
      );
    },

    serializeContent(markdown) {
      const frontMatter =
        this.isTemplate || isEmpty(this.frontMatter)
          ? ''
          : `---\n${stringify(this.frontMatter, FRONT_MATTER_YAML_OPTIONS)}---\n`;
      return `${frontMatter}${markdown}`;
    },
    startCollaborativeEditing() {
      if (
        !this.collaborativeEditingEnabled ||
        this.collaborationProvider ||
        this.isCollaborationInvalidated ||
        this.localDraft
      )
        return;

      const provider = this.createCollaborationProvider();

      if (!this.hasCollaborated) {
        try {
          this.draftAtJoin = readLocalDraft(this.pageInfo, true);
        } catch {
          this.draftAtJoin = null;
        }
      }
      provider.connect();
      this.collaborationProvider = provider;
      this.hasCollaborated = true;
    },

    stopCollaborativeEditing() {
      this.collaborationProvider?.destroy();
      this.collaborationProvider = null;
      if (!this.isCollaborationInvalidated) this.collaborationStallReason = null;
    },

    async copyContent() {
      try {
        await copyToClipboard(this.$refs.markdownEditor.getMarkdown());
        this.$toast.show(s__('WikiPage|Page content copied to clipboard.'));
      } catch {
        this.$toast.show(
          s__('WikiPage|Could not copy the page content. Select and copy it manually.'),
        );
      }
    },

    async copyLocalDraft() {
      try {
        await copyToClipboard(this.localDraftContent);
        this.$toast.show(s__('WikiPage|Local draft copied to clipboard.'));
      } catch {
        this.$toast.show(
          s__('WikiPage|Could not copy the local draft. Select and copy it manually.'),
        );
      }
    },

    async discardLocalDraftAndContinue() {
      const confirmed = await confirmAction(
        s__(
          'WikiPage|This removes the draft of this page saved in this browser. Shared changes are not affected.',
        ),
        {
          title: s__('WikiPage|Discard local draft?'),
          primaryBtnText: s__('WikiPage|Discard draft and continue'),
          primaryBtnVariant: 'danger',
          cancelBtnText: s__('WikiPage|Keep my draft'),
        },
      );
      if (!confirmed) return;

      let currentDraft;
      try {
        currentDraft = readLocalDraft(this.pageInfo, true);
      } catch {
        this.$toast.show(s__('WikiPage|Could not discard the local draft. Try again.'));
        return;
      }
      if (!isEqual(currentDraft, this.localDraft)) {
        this.localDraft = currentDraft;
        this.$toast.show(
          s__('WikiPage|Your local draft changed in another tab. Review it before continuing.'),
        );
        return;
      }
      try {
        this.clearDrafts();
        if (
          readLocalDraft(this.pageInfo, true).some(
            ({ value, version }) => value !== null || version !== null,
          )
        ) {
          this.$toast.show(s__('WikiPage|Could not discard the local draft. Try again.'));
          return;
        }
      } catch {
        this.$toast.show(s__('WikiPage|Could not discard the local draft. Try again.'));
        return;
      }

      const { format } = this;
      await this.applyVersion({ ...this.upstreamVersion(), format });
      this.conflict = CONFLICT.NONE;
      this.isFormDirty = false;
      this.path = this.pageInfo.slug;
      // Construct the provider before mounting an editor that can seed the shared document.
      this.localDraft = null;
      if (this.joinAfterDiscard) this.startCollaborativeEditing();
    },

    prepareCollaborativeEditing() {
      if (!this.collaborativeEditingEnabled || this.localDraft) return !this.localDraft;
      if (this.content !== (this.pageInfo.content || '') && !this.hasCollaborated) {
        const storedDraft = this.snapshotCurrentDraft();
        if (!storedDraft) {
          this.$toast.show(
            s__('WikiPage|Could not save your local draft. Copy your changes before you continue.'),
          );
          return false;
        }
        this.localDraft = storedDraft;
        this.joinAfterDiscard = getInitialEditingMode() === EDITING_MODE_CONTENT_EDITOR;
        return false;
      }
      this.startCollaborativeEditing();
      return true;
    },

    async changeFormat(format) {
      const previousFormat = this.format;
      this.format = format;
      if (getInitialEditingMode() === EDITING_MODE_CONTENT_EDITOR) {
        if (!this.prepareCollaborativeEditing() && !this.localDraft) {
          this.format = previousFormat;
          await this.$nextTick();
          this.$refs.formatSelect.$el.querySelector('select').value = previousFormat;
        }
      }
    },

    async submitForm() {
      if (this.isEditingBlocked || this.isCollaborationStalled || this.isSubmitting) return;
      this.setMissingFields();
      this.isSubmitting = true;
      if (this.collaborationProvider) await this.$nextTick();
      const version = this.collaborationVersion;
      const markdown = this.collaborationProvider
        ? this.$refs.markdownEditor.getMarkdown()
        : this.content;
      const rawContent = this.serializeContent(markdown);
      try {
        const continuation = this.collaborationProvider
          ? await this.collaborationProvider.startSave()
          : null;
        this.submission = continuation ? { content: rawContent, version, ...continuation } : null;
      } catch (error) {
        this.isSubmitting = false;
        this.submission = null;
        if (!this.isCollaborationStalled) {
          this.$toast.show(
            error.message === SAVE_REJECTION_BUSY
              ? s__('WikiPage|Another editor is saving this page. Try again.')
              : s__('WikiPage|Your changes could not be synchronized. Try saving again.'),
          );
        }
        return;
      }

      this.updateDrafts(version, markdown);
      this.isFormDirty = false;

      this.trackFormSubmit();
      this.trackWikiFormat();

      // Wait until form field values are refreshed
      await this.$nextTick();

      if (this.isCollaborationStalled) {
        this.isSubmitting = false;
        this.isFormDirty = true;
        return;
      }
      this.$refs.form.$el.submit();
    },

    generatePathFromTitle() {
      const prefix = this.isTemplate ? `${WIKI_TEMPLATES_DIR}/` : '';
      this.path = prefix + this.parentPath + this.pageTitle.replace(/ +/g, '-');
    },

    restorePagePath() {
      this.path = this.initialPath.startsWith(`${WIKI_TEMPLATES_DIR}/`)
        ? this.path.replace(new RegExp(`^${WIKI_TEMPLATES_DIR}/`), '')
        : this.initialPath;
    },

    onTitleUpdate() {
      if (!this.placeholderActive) {
        this.frontMatter.title = this.pageTitle;
        this.frontMatter = { ...this.frontMatter };
      }

      if (
        (this.shouldGeneratePathFromTitle || this.isTemplate) &&
        !this.placeholderActive &&
        this.pageTitle !== this.$options.i18n.title.defaultTitle &&
        this.pageTitle.trim().length
      ) {
        this.generatePathFromTitle();
      }
    },

    updateDrafts(lockVersion = this.collaborationVersion, content = this.content) {
      updateDraft(titleAutosaveKey(this.pageInfo), this.title, lockVersion);
      updateDraft(formatAutosaveKey(this.pageInfo), this.format, lockVersion);
      updateDraft(contentAutosaveKey(this.pageInfo), content, lockVersion);
      updateDraft(commitAutosaveKey(this.pageInfo), this.commitMessage, lockVersion);
    },

    clearDrafts() {
      clearDraftsAt(getPagePath(this.pageInfo));
    },

    shelveChanges() {
      // Their version is read-only, so the draft stored here is what survives leaving the page.
      if (this.isFormDirty) this.updateDrafts(getLockVersion(titleAutosaveKey(this.pageInfo)));
      this.shelf = this.currentVersion();
      return this.applyVersion(this.upstreamVersion());
    },

    unshelveChanges() {
      const { shelf } = this;
      this.shelf = null;
      return this.applyVersion(shelf);
    },

    async discardDraft() {
      const confirmed = await confirmAction(
        s__('WikiPage|Your changes to this page will be permanently deleted.'),
        {
          title: s__('WikiPage|Discard your changes?'),
          primaryBtnText: s__('WikiPage|Discard changes'),
          primaryBtnVariant: 'danger',
          cancelBtnText: s__('WikiPage|Keep my changes'),
        },
      );
      if (!confirmed) return;

      this.clearDrafts();
      this.conflict = CONFLICT.NONE;
      this.shelf = null;
      this.isFormDirty = false;
      await this.applyVersion(this.upstreamVersion());
      // The path is the page's name on save, so a leftover edit would rename the page.
      this.path = this.pageInfo.slug;
    },

    currentVersion() {
      const { pageTitle, format, content, commitMessage } = this;
      return { pageTitle, format, content, commitMessage };
    },

    upstreamVersion() {
      return {
        pageTitle: getUpstreamTitle(this.pageInfo, this.pageInfo.frontMatter).replace(
          'templates/',
          '',
        ),
        format: this.pageInfo.format || 'markdown',
        content: this.pageInfo.content || '',
        commitMessage: this.pageInfo.commitMessage || '',
      };
    },

    async applyVersion({ pageTitle, format, content, commitMessage }) {
      this.pageTitle = pageTitle;
      this.format = format;
      this.content = content;

      // The title watcher regenerates the commit message, so set it once that has run.
      await this.$nextTick();
      this.commitMessage = commitMessage;
      if (!this.commitMessage) this.updateCommitMessage();
    },

    onPageUnload() {
      // Their version is on screen; the draft was stored when it was shelved.
      if (this.isSubmitting || this.isEditingBlocked || this.hasLeftEditing) return;

      this.preserveDraftOnExit();
    },

    preserveDraftOnExit() {
      if (this.hasCollaborated) {
        // Acknowledged updates can expire with the shared session. Keep a local copy,
        // but never overwrite another tab's draft or unverified storage.
        try {
          if (this.draftAtJoin && isEqual(readLocalDraft(this.pageInfo, true), this.draftAtJoin)) {
            const content = this.collaborationProvider
              ? this.$refs.markdownEditor.getMarkdown()
              : this.content;
            const upstream = this.upstreamVersion();
            const matchesSaved =
              isEqual(
                { ...this.currentVersion(), content },
                {
                  ...upstream,
                  commitMessage: upstream.commitMessage || this.defaultCommitMessage(),
                },
              ) &&
              this.path === this.pageInfo.slug &&
              isEqual(this.frontMatter, this.pageInfo.frontMatter || {});
            if (
              matchesSaved &&
              !this.collaborationProvider?.needsRecovery &&
              !this.isCollaborationStalled &&
              !this.plainTextHoldsUnsynchronizedEdits
            ) {
              this.clearDrafts();
              this.draftAtJoin = null;
              const clearedDraft = readLocalDraft(this.pageInfo, true);
              if (clearedDraft.every(({ value, version }) => value === null && version === null))
                this.draftAtJoin = clearedDraft;
            } else {
              this.snapshotCurrentDraft();
            }
          }
        } catch {
          // Unreadable storage is not evidence that its draft can be replaced.
        }
      } else if (this.isFormDirty) {
        this.snapshotCurrentDraft();
      } else {
        this.clearDrafts();
      }
    },

    snapshotCurrentDraft() {
      clearDraft(recoveryAutosaveKey(this.pageInfo));
      // Keep a conflicting draft's old lock version, so the warning survives a reload.
      const lockVersion =
        this.conflict === CONFLICT.DRAFT
          ? getLockVersion(titleAutosaveKey(this.pageInfo))
          : this.collaborationVersion;
      const content = this.collaborationProvider
        ? this.$refs.markdownEditor.getMarkdown()
        : this.content;
      const values = {
        title: this.title,
        format: this.format,
        content,
        commit: this.commitMessage,
      };
      let expected;
      try {
        expected = readLocalDraft(this.pageInfo, true).map(({ field, version }) => ({
          field,
          value: values[field],
          version: lockVersion || version,
        }));
      } catch {
        // Still attempt recovery writes, but do not claim ownership of unverified storage.
      }
      this.updateDrafts(lockVersion, content);
      let storedDraft = null;
      try {
        const current = readLocalDraft(this.pageInfo, true);
        if (expected && isEqual(current, expected)) storedDraft = current;
      } catch {
        // A failed read must never authorise deleting another tab's draft on a later exit.
      }
      if (this.hasCollaborated) this.draftAtJoin = storedDraft;
      if (storedDraft && this.collaborationProvider && !this.plainTextHoldsUnsynchronizedEdits) {
        const upstream = this.upstreamVersion();
        const metadataMatches =
          this.pageTitle === upstream.pageTitle &&
          this.format === upstream.format &&
          this.commitMessage === (upstream.commitMessage || this.defaultCommitMessage()) &&
          this.path === this.pageInfo.slug &&
          isEqual(this.frontMatter, this.pageInfo.frontMatter || {});
        const state = metadataMatches && this.collaborationProvider.recoveryState;
        if (state)
          updateDraft(
            recoveryAutosaveKey(this.pageInfo),
            JSON.stringify({ draft: storedDraft, state }),
          );
      }
      return storedDraft;
    },

    updateCommitMessage() {
      if (!this.title) return;

      this.commitMessage = this.defaultCommitMessage();
    },

    defaultCommitMessage() {
      // Replace hyphens with spaces
      let newTitle = this.title.replace(/-+/g, ' ').replace('templates/', '');

      // Replace _sidebar with sidebar
      if (this.isCustomSidebar) {
        newTitle = this.title.replace('_sidebar', 'sidebar');
      }

      return sprintf(this.commitMessageI18n, { pageTitle: newTitle }, false);
    },

    notifyContentEditorActive() {
      this.isContentEditorActive = true;
      this.trackContentEditorLoaded();
      this.prepareCollaborativeEditing();
    },

    notifyContentEditorInactive() {
      const wasContentEditorActive = this.isContentEditorActive;
      const needsRecovery =
        this.collaborationProvider?.needsRecovery || this.isCollaborationStalled;
      this.isContentEditorActive = false;
      this.stopCollaborativeEditing();
      if (!wasContentEditorActive || !this.collaborativeEditingEnabled) return;

      this.plainTextHoldsUnsynchronizedEdits = needsRecovery;
      if (!needsRecovery) this.plainTextStartContent = this.content;
    },
    async beforeContentEditor(markdown) {
      if (this.localDraft) return false;
      if (this.isCollaborationInvalidated) return false;
      if (!this.hasCollaborated && this.collaborativeEditingEnabled) {
        this.content = markdown;
        return this.prepareCollaborativeEditing();
      }
      if (!this.collaborativeEditingEnabled || markdown === this.plainTextStartContent) return true;

      const discard = await confirmAction(
        this.plainTextHoldsUnsynchronizedEdits
          ? s__(
              "WikiPage|Switching to rich text will discard your changes that didn't synchronize and any changes made in plain text. Continue?",
            )
          : s__(
              'WikiPage|Switching to rich text will discard changes made in plain text. Continue?',
            ),
        {
          title: this.plainTextHoldsUnsynchronizedEdits
            ? s__('WikiPage|Discard unsynchronized changes?')
            : s__('WikiPage|Discard plain text changes?'),
          primaryBtnText: s__('WikiPage|Discard changes and switch'),
          cancelBtnText: s__('WikiPage|Keep editing in plain text'),
        },
      );

      if (discard) {
        this.plainTextHoldsUnsynchronizedEdits = false;
        this.content = this.plainTextStartContent;
        // Let MarkdownEditor receive the restored content before it mounts rich text.
        await this.$nextTick();
      }

      return discard;
    },

    trackFormSubmit() {
      // eslint-disable-next-line @gitlab/require-i18n-strings
      trackSavedUsingEditor(this.isContentEditorActive, 'Wiki');
    },

    trackWikiFormat() {
      this.track(WIKI_FORMAT_UPDATED_ACTION, {
        label: WIKI_FORMAT_LABEL,
        extra: {
          project_path: this.pageInfo.path,
          old_format: this.pageInfo.format,
          value: this.format,
        },
      });
    },

    trackContentEditorLoaded() {
      this.track(CONTENT_EDITOR_LOADED_ACTION);
    },

    submitFormWithShortcut() {
      if (this.viewingTheirVersion || this.isCollaborationStalled) return;

      this.submitForm();
    },

    setTemplate(template) {
      this.$refs.markdownEditor.setTemplate(template);
    },
    async cancelFormAction() {
      if (this.hasCollaborated) {
        const confirmed = await confirmAction(
          s__(
            'WikiPage|Changes you shared stay available to other editors, who might save them. Before you leave, copy any changes that are not synchronized yet.',
          ),
          {
            title: s__('WikiPage|Leave collaborative editing?'),
            primaryBtnText: this.$options.i18n.leaveEditing,
            cancelBtnText: s__('WikiPage|Keep editing'),
          },
        );
        if (!confirmed) return;

        this.preserveDraftOnExit();
        this.hasLeftEditing = true;
      }
      this.isFormDirty = false;

      if (this.pageInfo.persisted) {
        this.$emit('is-editing', false);
        return;
      }

      // A page that was never saved has no view to fall back to, so leave the form.
      // isValidURL is what visitUrl enforces; isSameOriginUrl alone also passes relative paths.
      const backUrl = getParameterByName(BACK_URL_PARAM);
      const useBackUrl = isValidURL(backUrl) && isSameOriginUrl(backUrl);
      visitUrl(useBackUrl ? backUrl : this.pageInfo.wikiPath);
    },

    isPrintableKey(event) {
      // More robust check for printable characters
      // Excludes control keys, function keys, etc.
      if (event.ctrlKey || event.metaKey || event.altKey) {
        return false;
      }

      // Check if it's a single printable character
      // This includes letters, numbers, symbols, space, etc.
      const { key } = event;
      return key.length === 1;
    },

    async initializeTitlePlaceholder() {
      if (this.pageInfo.persisted) return;

      const { pageTitle: upstreamTitle } = this.upstreamVersion();
      if (!upstreamTitle.endsWith('{new_page_title}')) return;

      this.parentPath = upstreamTitle.replace(/\{new_page_title\}$/, '');

      const notDraftTitles = [
        upstreamTitle,
        this.placeholderText,
        this.$options.i18n.title.defaultTitle,
      ];
      if (this.pageTitle.trim() && !notDraftTitles.includes(this.pageTitle)) {
        this.onTitleUpdate();
        return;
      }

      this.pageTitle = this.placeholderText;
      if (this.shouldGeneratePathFromTitle) {
        this.path = this.parentPath;
      }

      this.placeholderActive = true;

      await this.$nextTick();
      this.positionCursorForPlaceholder();
    },

    positionCursorForPlaceholder() {
      const input = this.$refs.titleInput?.$el || this.$refs.titleInput;
      if (input) {
        input.setSelectionRange(0, 0);
        input.focus();
      }
    },

    handleTitleInput(event) {
      const newValue = (event.target ? event.target.value : event).replace(
        /[\r\n\u2028\u2029]/g,
        ' ',
      );

      if (this.placeholderActive) {
        // Check if user has modified the placeholder area
        if (!newValue.includes(this.placeholderText)) {
          this.placeholderActive = false;
        }
      }

      this.pageTitle = newValue;
    },

    async handleTitleKeydown(event) {
      if (event.key === 'Enter') {
        event.preventDefault();
        if (event.ctrlKey || event.metaKey) this.submitFormWithShortcut();
        return;
      }

      if (this.placeholderActive && this.isPrintableKey(event)) {
        this.placeholderActive = false;
        this.pageTitle = '';
        await this.$nextTick();
        const input = this.$refs.titleInput?.$el || this.$refs.titleInput;
        if (input) {
          input.setSelectionRange(0, 0);
        }
      }
    },

    handleTitleFocus() {
      if (this.placeholderActive) {
        this.positionCursorForPlaceholder();
      }
    },

    setAutoGeneratedTitle() {
      this.pageTitle = this.$options.i18n.title.defaultTitle;
    },

    setAutoGeneratedPath() {
      const dateSegment = formatDate(Date.now(), AUTO_GENERATED_PATH_DATE_FORMAT);
      const prefix = this.isTemplate ? `${WIKI_TEMPLATES_DIR}/` : '';
      this.path = `${prefix}untitled-${dateSegment}`;
    },

    isAutoGeneratedPath(path) {
      const regex = new RegExp(`^(${WIKI_TEMPLATES_DIR}/)?untitled-\\d{14}$`);
      return regex.test(path);
    },

    setMissingFields() {
      // Ensure empty string with spaces don't prevent the placeholder from being shown
      this.pageTitle = this.pageTitle.trim();

      if (!this.pageTitle.trim().length) {
        this.setAutoGeneratedTitle();
      }
      if (!this.path.trim().length || (this.isTemplate && this.isAutoGeneratedPath(this.path))) {
        this.setAutoGeneratedPath();
      }
    },

    handleSave() {
      if (this.isEditingBlocked || this.isCollaborationStalled) return;

      if (this.useAutoCommitMessage) {
        this.submitForm();
      } else {
        this.commitMessageModalOpen = true;
      }
    },

    async handleSaveMessageModeSelect(value) {
      if (this.isEditingBlocked) return;
      const useAutoCommitMessage = value === SAVE_MESSAGE.AUTO;
      if (this.useAutoCommitMessage !== useAutoCommitMessage) {
        this.useAutoCommitMessage = useAutoCommitMessage;
        await this.updateCommitMessageModePreference(useAutoCommitMessage);
      }
      this.handleSave();
    },

    async updateCommitMessageModePreference(useAutoCommitMessage) {
      try {
        this.savingPreference = true;
        await this.$apollo.mutate({
          mutation: updateAutoCommitMessagePreference,
          variables: {
            input: {
              wikiUseAutoCommitMessage: useAutoCommitMessage,
            },
          },
          optimisticResponse: {
            userPreferencesUpdate: {
              __typename: 'UserPreferencesUpdatePayload',
              userPreferences: {
                __typename: 'UserPreferences',
                wikiUseAutoCommitMessage: useAutoCommitMessage,
              },
            },
          },
          update(cache, { data: { userPreferencesUpdate } }) {
            cache.updateQuery({ query: getAutoCommitMessagePreference }, (existingData) =>
              produce(existingData, (draft) => {
                if (draft?.currentUser?.userPreferences) {
                  draft.currentUser.userPreferences.wikiUseAutoCommitMessage =
                    userPreferencesUpdate.userPreferences.wikiUseAutoCommitMessage;
                }
              }),
            );
          },
        });
      } catch (e) {
        Sentry.captureException();
      } finally {
        this.savingPreference = false;
      }
    },
  },
};
</script>

<template>
  <gl-form
    ref="form"
    :action="formAction"
    method="post"
    class="wiki-form common-note-form"
    @submit.prevent="handleSave"
    @input="isFormDirty = true"
  >
    <input :value="csrfToken" type="hidden" name="authenticity_token" />
    <input v-if="pageInfo.persisted" type="hidden" name="_method" value="put" />
    <input
      :v-if="pageInfo.persisted"
      type="hidden"
      name="wiki[last_commit_sha]"
      :value="submission ? submission.version : collaborationVersion"
    />
    <template v-if="submission && submission.sessionId">
      <input name="collaboration_session_id" type="hidden" :value="submission.sessionId" />
      <input name="collaboration_save_id" type="hidden" :value="submission.saveId" />
    </template>
    <input :value="commitMessage" name="wiki[message]" type="hidden" />
    <input v-if="isCustomSidebar" value="_sidebar" name="wiki[title]" type="hidden" />

    <panel-actions-portal>
      <collaborators-indicator v-if="isCollaborating" :provider="collaborationProvider" />
      <gl-button-group>
        <gl-button
          variant="confirm"
          size="small"
          :loading="savingPreference || (isCollaborating && isSubmitting)"
          :disabled="isEditingBlocked || isCollaborationStalled"
          data-testid="wiki-submit-button"
          @click="handleSave"
          >{{ submitButtonText }}</gl-button
        >
        <gl-collapsible-listbox
          :selected="saveMessageMode"
          :disabled="isEditingBlocked || isCollaborationStalled"
          :items="$options.saveOptions"
          :toggle-text="s__('Wiki|Save and choose commit message')"
          variant="confirm"
          size="small"
          data-testid="wiki-submit-message-mode"
          text-sr-only
          @select="handleSaveMessageModeSelect"
        >
          <template #list-item="{ item }">
            <div class="gl-whitespace-nowrap gl-font-bold">{{ item.text }}</div>
            <div class="gl-text-subtle">{{ item.description }}</div>
          </template>
        </gl-collapsible-listbox>
      </gl-button-group>
      <gl-button v-if="hasCollaborated" category="tertiary" size="small" @click="copyContent">{{
        s__('WikiPage|Copy page content')
      }}</gl-button>
      <gl-button
        category="tertiary"
        size="small"
        data-testid="wiki-cancel-button"
        @click="cancelFormAction"
      >
        {{ hasCollaborated ? $options.i18n.leaveEditing : $options.i18n.cancel }}</gl-button
      >
      <delete-wiki-modal v-if="isCustomSidebar || isTemplate" />
    </panel-actions-portal>

    <div class="row">
      <div class="gl-col-sm-12 row-sm-5">
        <div v-if="checkingLocalDraft" class="gl-flex gl-items-center gl-gap-3 gl-py-5">
          <gl-loading-icon size="lg" />
          {{ s__('WikiPage|Checking your unsaved changes…') }}
        </div>
        <template v-else-if="localDraft">
          <gl-alert
            variant="warning"
            :dismissible="false"
            :primary-button-text="s__('WikiPage|Copy my draft')"
            :secondary-button-text="historyUrl ? $options.i18n.viewPageHistory : null"
            :secondary-button-link="historyUrl"
            @primary-action="copyLocalDraft"
          >
            {{
              s__(
                'WikiPage|You have a local draft of this page. Copy any content you want to keep, then discard the draft to join collaborative editing.',
              )
            }}
          </gl-alert>
          <gl-form-group :label="s__('WikiPage|Your local draft')" label-for="wiki_local_draft">
            <gl-form-textarea id="wiki_local_draft" :value="localDraftContent" readonly />
          </gl-form-group>
          <gl-button variant="danger" @click="discardLocalDraftAndContinue">
            {{ s__('WikiPage|Discard draft and continue') }}
          </gl-button>
        </template>
        <gl-form-group :label="$options.i18n.content.label" label-for="wiki_content" label-sr-only>
          <markdown-editor
            v-if="!localDraft"
            ref="markdownEditor"
            v-model="content"
            :form-field-props="formFieldProps"
            :render-markdown-path="pageInfo.markdownPreviewPath"
            :markdown-docs-path="pageInfo.markdownHelpPath"
            :uploads-path="pageInfo.uploadsPath"
            :enable-content-editor="isMarkdownFormat"
            :enable-preview="isMarkdownFormat"
            :autofocus="pageInfo.persisted"
            :enable-autocomplete="true"
            :autocomplete-data-sources="autocompleteDataSources"
            :drawio-enabled="drawioEnabled"
            supports-table-of-contents
            :disable-attachments="isTemplate"
            :collaboration-provider="collaborationProvider"
            :before-content-editor="beforeContentEditor"
            :custom-alert="collaborationAlert || staleAlert"
            :disabled="isEditingBlocked"
            immersive
            readable-width
            @content-editor="notifyContentEditorActive"
            @markdown-field="notifyContentEditorInactive"
            @keydown.ctrl.enter="submitFormWithShortcut"
            @keydown.meta.enter="submitFormWithShortcut"
          >
            <template #header>
              <div
                class="wiki-form-header gl-flex gl-items-start gl-bg-default"
                data-testid="wiki-form-actions"
              >
                <div
                  class="flexible-input-container -gl-ml-2 gl-mb-2 gl-flex gl-items-start gl-gap-2 gl-overflow-hidden gl-p-2"
                >
                  <h1 v-if="isCustomSidebar" class="gl-heading-1 !gl-mb-0">{{ sidebarTitle }}</h1>
                  <textarea
                    v-else
                    id="wiki_title"
                    ref="titleInput"
                    v-model="pageTitle"
                    class="flexible-input gl-heading-1 !gl-mb-0 gl-max-h-[4lh] gl-flex-1 gl-resize-none gl-overflow-x-hidden gl-overflow-y-scroll gl-rounded-md gl-border-none gl-bg-transparent gl-p-0 gl-shadow-none"
                    data-testid="wiki-title-textbox"
                    required
                    :readonly="isEditingBlocked"
                    :autofocus="!pageInfo.persisted"
                    :placeholder="titlePlaceholder"
                    :aria-label="titlePlaceholder"
                    @input="handleTitleInput"
                    @keydown="handleTitleKeydown"
                    @focus="handleTitleFocus"
                  ></textarea>
                  <gl-disclosure-dropdown
                    icon="chevron-down"
                    :toggle-text="s__('Wiki|Edit page options')"
                    text-sr-only
                    toggle-id="wiki-page-options"
                    :disabled="isEditingBlocked"
                    category="tertiary"
                    no-caret
                    fluid-width
                  >
                    <div class="gl-min-w-md gl-w-md gl-flex gl-flex-col !gl-p-5">
                      <gl-form-group
                        v-if="!isCustomSidebar"
                        :label="$options.i18n.path.label"
                        label-for="wiki_path"
                        :description="isTemplate ? null : $options.i18n.path.description"
                      >
                        <gl-form-input
                          id="wiki_path"
                          v-model="path"
                          name="wiki[title]"
                          data-testid="wiki-path-textbox"
                          class="form-control !gl-font-monospace"
                          :required="true"
                          :readonly="isTemplate"
                          :placeholder="$options.i18n.path.placeholder"
                        />
                        <template v-if="isTemplate" #description>
                          {{ $options.i18n.path.templateTitleHelp }}
                          <gl-button
                            v-if="isTemplateByPathOnly"
                            variant="link"
                            class="gl-align-baseline"
                            data-testid="convert-to-page-button"
                            @click="restorePagePath"
                            >{{ $options.i18n.path.restorePagePath }}</gl-button
                          >
                        </template>
                      </gl-form-group>
                      <gl-toggle
                        v-if="!isCustomSidebar && !isTemplate"
                        v-model="shouldGeneratePathFromTitle"
                        :label="$options.i18n.path.generateFromTitle"
                        :help="$options.i18n.path.generateFromTitleHelp"
                        label-position="top"
                        label-id="lock-path"
                        class="gl-mb-5"
                        data-testid="path-generation-toggle"
                      />
                      <gl-form-group :label="$options.i18n.format.label" label-for="wiki_format">
                        <gl-form-select
                          id="wiki_format"
                          ref="formatSelect"
                          :value="format"
                          name="wiki[format]"
                          :disabled="isContentEditorActive && isMarkdownFormat"
                          @input="changeFormat"
                        >
                          <option v-for="(key, label) of formatOptions" :key="key" :value="key">
                            {{ label }}
                          </option>
                        </gl-form-select>
                      </gl-form-group>
                      <gl-form-group
                        v-if="!isTemplate"
                        :label="$options.i18n.template.label"
                        :description="templateDescription"
                        label-for="wiki_template"
                        class="gl-mb-0"
                      >
                        <wiki-template
                          :format="format"
                          :templates="templates"
                          :disabled="isCollaborating"
                          @input="setTemplate"
                        />
                      </gl-form-group>
                    </div>
                  </gl-disclosure-dropdown>
                </div>
              </div>
            </template>
          </markdown-editor>
          <input
            name="wiki[content]"
            type="hidden"
            :value="submission ? submission.content : rawContent"
          />
        </gl-form-group>
      </div>
    </div>

    <gl-modal
      v-model="commitMessageModalOpen"
      modal-id="commit-message-modal"
      data-testid="commit-message-modal"
      :title="s__('WikiPage|Add a commit message')"
      :action-primary="messageModalAction.primary"
      :action-cancel="messageModalAction.cancel"
      @primary="submitForm"
    >
      <gl-form-group
        :label="$options.i18n.commitMessage.label"
        label-for="wiki_message"
        label-sr-only
      >
        <gl-form-textarea
          id="wiki_message"
          v-model.trim="commitMessage"
          class="form-control"
          data-testid="wiki-message-textbox"
          :placeholder="$options.i18n.commitMessage.label"
        />
      </gl-form-group>
      <gl-toggle
        :value="useAutoCommitMessage"
        :label="s__('WikiPage|Use the default commit message for future saves')"
        :help="s__('WikiPage|Wiki pages save without opening this dialog.')"
        :disabled="savingPreference"
        label-position="left"
        data-testid="auto-commit-message-toggle"
        @change="updateCommitMessageModePreference"
      />
    </gl-modal>
  </gl-form>
</template>
