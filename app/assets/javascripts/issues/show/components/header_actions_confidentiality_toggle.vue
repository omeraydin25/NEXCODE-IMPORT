<script>
import { GlDisclosureDropdownItem, GlToastMixin } from '@gitlab/ui';

import { createAlert } from '~/alert';
import { s__, __, sprintf } from '~/locale';

import { confidentialityQueries } from '~/sidebar/queries/constants';
import { issuableTypeText } from '~/issues/constants';

export default {
  name: 'HeaderActionsConfidentialityToggle',
  components: {
    GlDisclosureDropdownItem,
  },
  mixins: [GlToastMixin],
  inject: ['iid', 'issueType', 'projectPath', 'fullPath'],
  emits: ['close-actions-dropdown'],
  data() {
    return {
      confidential: false,
    };
  },
  apollo: {
    confidential: {
      query() {
        return confidentialityQueries[this.issueType].query;
      },
      variables() {
        return {
          fullPath: this.fullPath,
          iid: String(this.iid),
        };
      },
      update(data) {
        return data.namespace?.issuable?.confidential || false;
      },
      skip() {
        return !this.iid;
      },
      error() {
        createAlert({
          message: sprintf(
            __('Something went wrong while getting %{issuableType} confidentiality status.'),
            {
              issuableType: this.issueTypeText,
            },
          ),
        });
      },
    },
  },
  computed: {
    issueTypeText() {
      const { issueType } = this;

      return issuableTypeText[issueType] ?? issueType;
    },
    confidentialItem() {
      return {
        text: this.confidential
          ? s__('WorkItem|Turn off confidentiality')
          : s__('WorkItem|Turn on confidentiality'),
        icon: this.confidential ? 'eye' : 'eye-slash',
      };
    },
    confidentialityText() {
      return this.confidential
        ? s__('WorkItem|Confidentiality turned on.')
        : s__('WorkItem|Confidentiality turned off.');
    },
  },
  methods: {
    handleToggleWorkItemConfidentiality() {
      this.$apollo
        .mutate({
          mutation: confidentialityQueries[this.issueType].mutation,
          variables: {
            input: {
              iid: String(this.iid),
              projectPath: this.projectPath,
              confidential: !this.confidential,
            },
          },
        })
        .then(
          ({
            data: {
              issuableSetConfidential: { errors },
            },
          }) => {
            if (errors.length) {
              createAlert({
                message: errors[0],
              });
            } else {
              this.$emit('close-actions-dropdown');
              this.$toast.show(this.confidentialityText);
            }
          },
        )
        .catch(() => {
          createAlert({
            message: sprintf(
              __('Something went wrong while setting %{issuableType} confidentiality.'),
              {
                issuableType: this.issueTypeText,
              },
            ),
          });
        });
    },
  },
};
</script>

<template>
  <gl-disclosure-dropdown-item
    :item="confidentialItem"
    data-testid="confidentiality-toggle-action"
    @action="handleToggleWorkItemConfidentiality"
  />
</template>
