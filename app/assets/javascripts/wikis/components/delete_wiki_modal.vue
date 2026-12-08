<script>
import { GlButton, GlDisclosureDropdownItem, GlModal, GlModalDirective } from '@gitlab/ui';
import { escape } from 'lodash-es';
import { s__, __, sprintf } from '~/locale';
import { isTemplate } from '../utils';

export default {
  name: 'DeleteWikiModal',
  components: {
    GlModal,
    GlButton,
    GlDisclosureDropdownItem,
  },
  directives: {
    GlModal: GlModalDirective,
  },
  inject: ['wikiUrl', 'pageHeading', 'csrfToken', 'pagePersisted'],
  props: {
    showAsDropdownItem: {
      type: Boolean,
      required: false,
      default: false,
    },
    modalId: {
      type: String,
      required: false,
      default: 'delete-wiki-modal',
    },
  },
  computed: {
    isTemplate,
    title() {
      let title = this.isTemplate
        ? s__('WikiPageConfirmDelete|Delete template "%{pageTitle}"?')
        : s__('WikiPageConfirmDelete|Delete page "%{pageTitle}"?');
      if (this.isCustomSidebar) {
        title = s__('WikiPageConfirmDelete|Delete custom sidebar?');
      }
      return sprintf(title, { pageTitle: escape(this.pageHeading) }, false);
    },
    primaryProps() {
      let deleteText = this.deleteTemplateText;
      if (this.isCustomSidebar) deleteText = s__('WikiPageConfirmDelete|Delete');

      return {
        text: deleteText,
        attributes: {
          variant: 'danger',
          'data-testid': 'confirm-deletion-button',
        },
      };
    },
    deleteTemplateText() {
      let buttonText = this.isTemplate
        ? s__('WikiPageConfirmDelete|Delete template')
        : s__('WikiPageConfirmDelete|Delete page');

      if (this.isCustomSidebar) buttonText = s__('WikiPageConfirmDelete|Delete custom sidebar');

      return buttonText;
    },
    modalBody() {
      let body = this.isTemplate
        ? s__('WikiPageConfirmDelete|Are you sure you want to delete this template?')
        : s__('WikiPageConfirmDelete|Are you sure you want to delete this page?');
      if (this.isCustomSidebar)
        body = s__('WikiPageConfirmDelete|Are you sure you want to delete the custom sidebar?');

      return body;
    },
    cancelProps() {
      return {
        text: __('Cancel'),
      };
    },
    listItem() {
      return {
        text: this.deleteTemplateText,
        variant: 'danger',
        extraAttrs: {
          'data-testid': 'page-delete-button',
        },
      };
    },
    isCustomSidebar() {
      return this.wikiUrl.endsWith('_sidebar');
    },
  },
  methods: {
    onSubmit() {
      window.onbeforeunload = null;
      this.$refs.form.submit();
    },
  },
  modal: {
    modalId: 'delete-wiki-modal',
  },
};
</script>

<template>
  <div v-if="pagePersisted">
    <gl-disclosure-dropdown-item
      v-if="showAsDropdownItem"
      v-gl-modal="modalId"
      :item="listItem"
      icon="remove"
    />
    <gl-button
      v-else
      v-gl-modal="modalId"
      category="secondary"
      variant="danger"
      size="small"
      data-testid="delete-button"
    >
      {{ deleteTemplateText }}
    </gl-button>
    <gl-modal
      :title="title"
      :action-primary="primaryProps"
      :action-cancel="cancelProps"
      :modal-id="modalId"
      size="sm"
      @ok="onSubmit"
    >
      {{ modalBody }}
      <form ref="form" :action="wikiUrl" method="post">
        <input ref="method" type="hidden" name="_method" value="delete" />
        <input :value="csrfToken" type="hidden" name="authenticity_token" />
      </form>
    </gl-modal>
  </div>
</template>
