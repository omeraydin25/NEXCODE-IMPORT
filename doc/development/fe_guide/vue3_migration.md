---
stage: none
group: unassigned
info: Any user with at least the Maintainer role can merge updates to this content. For details, see <https://docs.gitlab.com/development/development_processes/#development-guidelines-review>.
title: Migration to Vue 3
---

The migration from Vue 2 to 3 is tracked in epic [&6252](https://gitlab.com/groups/gitlab-org/-/work_items/6252).

To ease migration to Vue 3.x, we have added [ESLint rules](https://gitlab.com/gitlab-org/frontend/eslint-plugin/-/merge_requests/50)
that prevent us from using the following deprecated features in the codebase.

## How GitLab runs Vue 3

GitLab runs Vue 3 through `@vue/compat`.
Rspack, Vite, and Jest use module aliasing to swap out
certain dependencies, including Vue itself, for their Vue 3-compatible counterparts.

Some of these replacement libraries are maintained by the team. They act as thin wrappers around existing
libraries, making them Vue 3-compatible without requiring any changes in consumer code.

## Compatibility changes

The changes below are the ones this migration hits most often, not the whole surface. An app can
break on anything it imports, so treat this list as a starting point rather than a checklist. The
libraries aliased in `config/vue3migration/aliases.js`, such as `vuex`, `vue-router`,
`vue-apollo`, `portal-vue`, `vuedraggable`, and the virtual scrollers, run through a Vue 3 shim and
are the most sensitive to a migration.

### Vue filters

**Why**

Filters [are removed](https://github.com/vuejs/rfcs/blob/master/active-rfcs/0015-remove-filters.md) from the Vue 3 API completely.

**What to use instead**

Component's computed properties / methods or external helpers.

### Event hub

**Why**

`$on`, `$once`, and `$off` methods [are removed](https://github.com/vuejs/rfcs/blob/master/active-rfcs/0020-events-api-change.md) from the Vue instance, so in Vue 3 it can't be used to create an event hub.
The `bv::show::tooltip` and `bv::hide::tooltip` BootstrapVue root events rely on the same `$root.$on` mechanism.
See [Tooltips on elements that cannot take focus](accessibility/best_practices.md#tooltips-on-elements-that-cannot-take-focus).

**When to use**

If you are in a Vue app that doesn't use any event hub, try to avoid adding a new one unless absolutely necessary. For example, if you need a child component to react to its parent's event, it's preferred to pass a prop down. Then, use the watch property on that prop in the child component to create the desired side effect.

If you need cross-component communication (between different Vue apps), then perhaps introducing a hub is the right decision.

**What to use instead**

We have created a factory that you can use to instantiate a new [mitt](https://github.com/developit/mitt)-like event hub.

This makes it easier to migrate existing event hubs to the new recommended approach, or
to create new ones.

```javascript
import createEventHub from '~/helpers/event_hub_factory';

export default createEventHub();
```

Event hubs created with the factory expose the same methods as Vue 2 event hubs (`$on`, `$once`, `$off` and
`$emit`), making them backward compatible with our previous approach.

### \<template functional>

**Why**

In Vue 3, `{ functional: true }` option [is removed](https://github.com/vuejs/rfcs/blob/functional-async-api-change/active-rfcs/0007-functional-async-api-change.md) and `<template functional>` is no longer supported.

**What to use instead**

Functional components must be written as plain functions:

```javascript
import { h } from 'vue'

const FunctionalComp = (props, slots) => {
  return h('div', `Hello! ${props.name}`)
}
```

It is not recommended to replace stateful components with functional components unless you absolutely need a performance improvement right now. In Vue 3, performance gains for functional components are negligible.

### Old slots syntax with `slot` attribute

**Why**

In Vue 2.6 `slot` attribute was already deprecated in favor of `v-slot` directive. The `slot` attribute usage is still allowed and sometimes we prefer using it because it simplifies unit tests (with old syntax, slots are rendered on `shallowMount`). However, in Vue 3 we can't use old syntax anymore.

**What to use instead**

The syntax with `v-slot` directive. To fix rendering slots in `shallowMount`, we need to stub a child component with slots explicitly.

```html
<!-- MyAwesomeComponent.vue -->
<script>
import SomeChildComponent from './some_child_component.vue'

export default {
  components: {
    SomeChildComponent
  }
}

</script>

<template>
  <div>
    <h1>Hello GitLab!</h1>
    <some-child-component>
      <template #header>
        Header content
      </template>
    </some-child-component>
  </div>
</template>
```

```javascript
// MyAwesomeComponent.spec.js

import SomeChildComponent from '~/some_child_component.vue'

shallowMount(MyAwesomeComponent, {
  stubs: {
    SomeChildComponent
  }
})
```

### Props default function `this` access

**Why**

In Vue 3, props default value factory functions no longer have access to `this`
(the component instance).

**What to use instead**

Write a computed prop that resolves the desired value from other props. This
works in both Vue 2 and 3.

```html
<script>
export default {
  props: {
    metric: {
      type: String,
      required: true,
    },
    title: {
      type: String,
      required: false,
      default: null,
    },
  },
  computed: {
    actualTitle() {
      return this.title ?? this.metric;
    },
  },
}

</script>

<template>
  <div>{{ actualTitle }}</div>
</template>
```

[In Vue 3](https://v3-migration.vuejs.org/breaking-changes/props-default-this.html),
the props default value factory is passed the raw props as an argument, and can
also access injections.

### `Vue.observable`

**Why?**

`Vue.observable` creates reactive state that is tied to the Vue version that created it.
In the hybrid Vue 2/Vue 3 infection system, modules can be duplicated - one copy for
each Vue version. When these modules use `Vue.observable()`, each copy creates its own
separate reactive object, so state changes in one are invisible to the other.

**What to use instead**

Use `observable()` from `~/lib/utils/observable`:

```javascript
import { observable } from '~/lib/utils/observable';

// Before
export const state = Vue.observable({ count: 0 });

// After
export const state = observable('unique_key', { count: 0 });
```

The `observable(key, defaults)` function:

- Stores a single canonical state in a global registry keyed by `key`
- Creates a per-Vue-context reactive mirror via `Vue.observable()` internally
- Returns a Proxy that syncs writes to all mirrors across Vue versions
- Supports flat objects, getters, and methods

The `key` must be a unique string identifier (for example, `'super_sidebar_state'`). It ensures
both module copies share the same underlying state.

An ESLint rule (`no-restricted-properties`) enforces this - direct `Vue.observable` usage
produces a lint error.

**Limitations**

- **Flat objects only**: Nested mutations like `state.nested.prop = value` or `state.array.push(item)` do not sync across Vue versions. Refactor to top-level property replacement instead:

  ```javascript
  // Instead of: state.items.push(newItem)
  state.items = [...state.items, newItem];

  // Instead of: state.config[key] = value
  state.config = { ...state.config, [key]: value };
  ```

### Handling libraries that do not work with `@vue/compat`

**Problem**

Some libraries rely on Vue.js 2 internals. They might not work with `@vue/compat`, so we have added an adapter or replacements as a compatibility layer.

**Goals**

- We should add as few changes as possible to existing code to support new libraries. Instead, we should add new code, which acts as a facade, making the new version compatible with the old one
- The aliases that load a facade instead of the original library should live in the tooling (Rspack, Vite, and Jest configuration), not in application code
- All facades specific to migration should live in the same directory to simplify future migration steps

## Common migration issues

### Vue Router props reactivity

Router props passed with the `props` function are not reactive in Vue 3. Use computed properties
that read from `this.$route` instead.

```javascript
// Component - use computed property instead of props
computed: {
  currentPath() {
    return this.$route?.params.path || '';
  }
}
```

### Watch expressions

Watch specific route properties using string paths, not the entire `$route` object. You can still
use `deep: true` with `$route`, but it adds performance overhead. Watching specific properties is
more efficient and explicit about your component's dependencies.

```javascript
watch: {
  '$route.params.path'() {
    this.fetchData();
  }
}
```

## Testing

For more information about implementing or fixing tests that fail while using Vue 3, read the
[Vue 3 testing guide](../testing_guide/testing_vue3.md).

## Updating `@vue/compat` patches

See [this document](https://gitlab.com/gitlab-org/frontend/vuejs-core/-/blob/v3.5.30-gitlab-hybrid/README.md) for information about how to update our `@vue/compat` patches, as it can be tricky.
