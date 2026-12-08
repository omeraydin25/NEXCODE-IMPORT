import { mapState } from 'pinia';
import { useDiffsView } from '~/rapid_diffs/stores/diffs_view';
import { pinia } from '~/pinia/instance';
import HiddenFilesWarning from '~/diffs/components/hidden_files_warning.vue';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';

export function initHiddenFilesWarning(el) {
  initVueApp({
    el,
    name: 'HiddenFilesWarningRoot',
    pinia,
    component: {
      name: 'HiddenFilesWarningApp',
      computed: {
        ...mapState(useDiffsView, ['overflow', 'totalFilesCount']),
      },
      render(h) {
        if (!this.overflow) return null;

        return h(HiddenFilesWarning, {
          props: {
            total: this.totalFilesCount,
            visible: this.overflow?.visibleCount,
            plainDiffPath: this.overflow?.diffPath,
            emailPatchPath: this.overflow?.emailPath,
          },
        });
      },
    },
  });
}
