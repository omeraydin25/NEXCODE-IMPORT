import { getIdFromGraphQLId } from '~/graphql_shared/utils';
import { mergeUrlParams } from '~/lib/utils/url_utility';
import axios from '~/lib/utils/axios_utils';
import { __ } from '~/locale';
import { createAlert } from '~/alert';
import descriptionVersionDetailsQuery from '../graphql/notes/description_version_details.query.graphql';

export default {
  data() {
    return {
      isDescriptionVersionExpanded: false,
      noteDeleted: false,
      descriptionVersionDetails: null,
    };
  },
  computed: {
    systemNoteDescriptionVersion() {
      return this.note.systemNoteMetadata?.descriptionVersion;
    },
    descriptionVersionDiffPath() {
      return this.descriptionVersionDetails?.diffPath;
    },
    descriptionVersionDeletePath() {
      return this.descriptionVersionDetails?.deletePath;
    },
    descriptionVersionStartId() {
      return getIdFromGraphQLId(this.systemNoteDescriptionVersion?.startVersionId);
    },
    isDescriptionVersionDeleted() {
      return this.systemNoteDescriptionVersion?.deleted;
    },
    canDeleteDescriptionVersion() {
      return this.descriptionVersionDetails?.canDelete;
    },
    canSeeDescriptionVersion() {
      return Boolean(
        this.note.systemNoteMetadata?.descriptionDiffAvailable &&
        this.descriptionVersionId &&
        !this.isDescriptionVersionDeleted,
      );
    },
    displayDeleteButton() {
      return (
        this.canDeleteDescriptionVersion && !this.noteDeleted && !this.isDescriptionVersionDeleted
      );
    },
    shouldShowDescriptionVersion() {
      return this.canSeeDescriptionVersion && this.isDescriptionVersionExpanded;
    },
    descriptionVersionToggleIcon() {
      return this.isDescriptionVersionExpanded ? 'chevron-up' : 'chevron-down';
    },
  },
  methods: {
    async fetchDescriptionVersion({ endpoint, startingVersion, versionId }) {
      let requestUrl = endpoint;

      if (startingVersion) {
        requestUrl = mergeUrlParams({ start_version_id: startingVersion }, requestUrl);
      }

      this.isLoadingDescriptionVersion = true;

      await axios
        .get(requestUrl)
        .then((res) => {
          this.isLoadingDescriptionVersion = false;
          this.descriptionVersions = {
            ...this.descriptionVersions,
            [versionId]: res.data,
          };
        })
        .catch(() => {
          createAlert({
            message: __(
              'Something went wrong while fetching description changes. Please try again.',
            ),
          });
        })
        .finally(() => {
          this.isLoadingDescriptionVersion = false;
        });
    },
    async softDeleteDescriptionVersion({ endpoint, startVersion, versionId }) {
      let requestUrl = endpoint;

      if (startVersion) {
        requestUrl = mergeUrlParams({ start_version_id: startVersion }, requestUrl);
      }

      await axios
        .delete(requestUrl)
        .then(() => {
          this.noteDeleted = true;
          // no need to use vue.set the next time , first time ensures that it is reactive
          this.descriptionVersions[versionId] = '<span>Deleted</span>';
        })
        .catch((error) => {
          createAlert({
            message: __(
              'Something went wrong while deleting description changes. Please try again.',
            ),
          });
          throw new Error(error);
        });
    },
    async fetchDescriptionVersionDetails() {
      const { data } = await this.$apollo.query({
        query: descriptionVersionDetailsQuery,
        variables: { noteId: this.note.id },
      });

      const descriptionVersion = data.note?.systemNoteMetadata?.descriptionVersion;

      // The version can be deleted or lose its license after the page loads.
      if (!descriptionVersion?.diffPath) {
        throw new Error('Description version diffPath is missing');
      }

      this.descriptionVersionDetails = descriptionVersion;
    },
    async toggleDescriptionVersion() {
      this.isDescriptionVersionExpanded = !this.isDescriptionVersionExpanded;

      const versionId = this.descriptionVersionId;

      if (this.descriptionVersions?.[versionId]) {
        return false;
      }

      if (!this.descriptionVersionDetails) {
        try {
          this.isLoadingDescriptionVersion = true;
          await this.fetchDescriptionVersionDetails();
        } catch (error) {
          this.isLoadingDescriptionVersion = false;
          this.isDescriptionVersionExpanded = false;
          createAlert({
            message: __(
              'Something went wrong while fetching description changes. Please try again.',
            ),
            captureError: true,
            error,
          });
          return false;
        }
      }

      const startingVersion = this.descriptionVersionStartId;

      return this.fetchDescriptionVersion({
        endpoint: this.descriptionVersionDiffPath,
        startingVersion,
        versionId,
      });
    },
    deleteDescriptionVersion() {
      return this.softDeleteDescriptionVersion({
        endpoint: this.descriptionVersionDeletePath,
        startVersion: this.descriptionVersionStartId,
        versionId: this.descriptionVersionId,
      }).catch(() => {
        this.noteDeleted = false;
      });
    },
  },
};
