/**
 * RouterViewWithSlot forwards to Vue Router 4's <router-view>, which supports
 * `v-slot="{ Component, route }"` natively. It existed to backport that API to
 * Vue Router 3 under Vue 2.
 *
 * To retire this file:
 *
 * 1. Find all consumers: e.g. grep -rl "router_view_with_slot" app/ ee/ jh/
 * 2. In each consumer's template, rename <router-view-with-slot> to
 *    <router-view>. Keep all attributes and slot content unchanged.
 * 3. Remove the RouterViewWithSlot import and its components registration.
 * 4. Delete this file and
 *    spec/frontend/vue_shared/spa/components/router_view_with_slot_spec.js.
 */
export default {
  name: 'RouterViewWithSlot',
  render() {
    // eslint-disable-next-line no-restricted-syntax -- this file is retired as described above
    return this.$createElement('router-view', { attrs: this.$attrs }, this.$scopedSlots);
  },
};
