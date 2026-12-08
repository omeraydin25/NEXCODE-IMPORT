import { initUserMemoryApp } from 'ee/ai/user_memory';
import UserMemoryApp from 'ee/ai/user_memory/components/user_memory_app.vue';
import { resetHTMLFixture, setHTMLFixture } from 'helpers/fixtures';
import { getFirstComponentChild } from '~/lib/utils/vue3compat/get_first_component_child';
import { unmountVueApp } from '~/lib/utils/vue3compat/init_vue_app';

describe('initUserMemoryApp', () => {
  let vm;

  afterEach(() => {
    unmountVueApp(vm);
    resetHTMLFixture();
  });

  it('returns null when the mount element is missing', () => {
    expect(initUserMemoryApp()).toBeNull();
  });

  it('mounts the Memory app on #js-user-memory-app', () => {
    setHTMLFixture('<div id="js-user-memory-app"></div>');

    vm = initUserMemoryApp();

    expect(getFirstComponentChild(vm).$options.name).toBe(UserMemoryApp.name);
    expect(document.querySelector('[data-testid="user-memory-app"]')).not.toBeNull();
  });

  it('passes the dataset to the Memory app as props', () => {
    setHTMLFixture(
      '<div id="js-user-memory-app" data-default-group-id="gid://gitlab/Group/1" data-max-length="500" data-organization-id="gid://gitlab/Organizations::Organization/1" data-show-group-selector="true"></div>',
    );

    vm = initUserMemoryApp();

    expect(getFirstComponentChild(vm).$props).toMatchObject({
      defaultGroupId: 'gid://gitlab/Group/1',
      maxLength: 500,
      organizationId: 'gid://gitlab/Organizations::Organization/1',
      showGroupSelector: true,
    });
  });

  it('defaults the props when the dataset is absent', () => {
    setHTMLFixture('<div id="js-user-memory-app"></div>');

    vm = initUserMemoryApp();

    expect(getFirstComponentChild(vm).$props).toMatchObject({
      defaultGroupId: null,
      organizationId: null,
      showGroupSelector: false,
    });
  });
});
