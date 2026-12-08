import { defineStore } from 'pinia';

export const useSessionsDrawer = defineStore('sessionsDrawer', {
  state: () => ({
    open: false,
    expanded: false,
  }),
  actions: {
    openDrawer() {
      this.open = true;
    },
    closeDrawer() {
      this.open = false;
      this.expanded = false;
    },
    expand() {
      this.expanded = true;
    },
    collapse() {
      this.expanded = false;
    },
  },
});
