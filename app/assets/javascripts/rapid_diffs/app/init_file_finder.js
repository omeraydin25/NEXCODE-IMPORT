import { reactive } from 'vue';
import { mapState } from 'pinia';
import { pinia } from '~/pinia/instance';
import { useFileBrowser } from '~/diffs/stores/file_browser';
import FindFile from '~/vue_shared/components/file_finder/index.vue';
import { Mousetrap } from '~/lib/mousetrap';
import { keysFor, MR_GO_TO_FILE } from '~/behaviors/shortcuts/keybindings';
import { addShortcutsExtension } from '~/behaviors/shortcuts';
import { initVueApp } from '~/lib/utils/vue3compat/init_vue_app';

function createFileFinderShortcuts(toggleFinder) {
  // Extensions are instantiated after the global shortcuts bind `t` (find file),
  // so binding here deterministically gives `t` to the finder.
  return class ShortcutsFileFinder {
    constructor() {
      Mousetrap.bind(keysFor(MR_GO_TO_FILE), (e) => {
        e?.preventDefault?.();
        toggleFinder();
      });
    }
  };
}

export function initFileFinder({ goToFile }) {
  const el = document.getElementById('js-diff-file-finder');
  if (!el) return null;

  const finder = reactive({ visible: false });
  const toggle = (value) => {
    finder.visible = value;
  };

  const vm = initVueApp({
    el,
    name: 'RapidDiffsFileFinder',
    pinia,
    component: {
      name: 'RapidDiffsFileFinderApp',
      computed: {
        ...mapState(useFileBrowser, ['flatBlobsList', 'isLoadingFileBrowser']),
      },
      render(h) {
        return h(FindFile, {
          props: {
            files: this.flatBlobsList,
            visible: finder.visible,
            loading: this.isLoadingFileBrowser,
            showDiffStats: true,
            clearSearchOnClose: false,
          },
          on: {
            toggle,
            click: (file) => goToFile(file.fileHash),
          },
          class: ['diff-file-finder'],
        });
      },
    },
  });

  addShortcutsExtension(createFileFinderShortcuts(() => toggle(!finder.visible)));

  return vm;
}
