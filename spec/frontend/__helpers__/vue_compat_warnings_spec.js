/* eslint-disable no-console */
import { forgetConsoleCalls, getConsoleCalls } from 'helpers/console_watcher';
import HelpIcon from '~/vue_shared/components/help_icon/help_icon.vue';
import {
  createCompatReporter,
  findReader,
  getEnforcedKeys,
  getOwnerFile,
  getStackOwner,
  hasOwnOption,
  isReadByDependency,
} from './vue_compat_warnings';

const OUR_FILE = 'app/assets/javascripts/foo/components/foo.vue';
const GITLAB_UI_FILE = 'node_modules/@gitlab/ui/src/components/base/button/button.vue';

const stackFrom = (...frames) =>
  ['Error', ...frames.map((frame) => `    at fn (${frame}:1:2)`)].join('\n');
const OUR_STACK = stackFrom('node_modules/@vue/compat/dist/vue.cjs.js', OUR_FILE);

const vmFor = (definition) => ({ $: { type: definition } });

describe('__helpers__/vue_compat_warnings', () => {
  describe('vue_jest_transformer', () => {
    const HELP_ICON_FILE = 'app/assets/javascripts/vue_shared/components/help_icon/help_icon.vue';

    it('tags each SFC with its path in the repository', () => {
      // eslint-disable-next-line no-underscore-dangle
      expect(HelpIcon.__sourceFile).toBe(HELP_ICON_FILE);
    });

    it('registers each SFC by its path', () => {
      expect(global.gitlabVueSourceFiles.get(HELP_ICON_FILE)).toBe(HelpIcon);
    });
  });

  describe('getEnforcedKeys', () => {
    it('returns the keys set to true', () => {
      expect(
        getEnforcedKeys(
          { INSTANCE_SET: 'suppress-warning', WATCH_ARRAY: 'suppress-warning' },
          { INSTANCE_SET: true, WATCH_ARRAY: false },
        ),
      ).toEqual(['INSTANCE_SET']);
    });

    it.each([false, true, undefined])(
      'throws when compatConfig sets an enforced key to %s',
      (value) => {
        expect(() => getEnforcedKeys({ INSTANCE_SET: value }, { INSTANCE_SET: true })).toThrow(
          'jestCompatConfig enforces INSTANCE_SET',
        );
      },
    );
  });

  describe('hasOwnOption', () => {
    it.each`
      description         | definition
      ${'the definition'} | ${{ destroyed() {} }}
      ${'a mixin'}        | ${{ mixins: [{ destroyed() {} }] }}
      ${'extends'}        | ${{ extends: { mixins: [{ destroyed() {} }] } }}
    `('finds the option in $description', ({ definition }) => {
      expect(hasOwnOption(definition, 'destroyed')).toBe(true);
    });

    it('does not find an option that only a global mixin adds', () => {
      expect(hasOwnOption({ name: 'Foo', mixins: [{ created() {} }] }, 'destroyed')).toBe(false);
    });
  });

  describe('isReadByDependency', () => {
    it.each`
      reader                                                                    | expected
      ${OUR_FILE}                                                               | ${false}
      ${'node_modules/pinia/dist/pinia.mjs'}                                    | ${true}
      ${'vendor/assets/javascripts/vue-virtual-scroller/src/mixins/idState.js'} | ${true}
      ${'spec/frontend/foo/components/foo_spec.js'}                             | ${true}
      ${'ee/spec/frontend/foo/components/foo_spec.js'}                          | ${true}
    `('returns $expected when $reader reads the property', ({ reader, expected }) => {
      expect(
        isReadByDependency(stackFrom('node_modules/@vue/compat/dist/vue.cjs.js', reader)),
      ).toBe(expected);
    });
  });

  describe('getOwnerFile', () => {
    it('returns the file of our component', () => {
      expect(getOwnerFile('INSTANCE_SET', vmFor({ __sourceFile: OUR_FILE }), OUR_STACK)).toBe(
        OUR_FILE,
      );
    });

    it.each`
      description                           | key                    | definition
      ${'a gitlab-ui component'}            | ${'INSTANCE_SET'}      | ${{ __sourceFile: GITLAB_UI_FILE }}
      ${'a component with no file'}         | ${'INSTANCE_SET'}      | ${{ name: 'Stub' }}
      ${'a component with a marker'}        | ${'INSTANCE_SET'}      | ${{ __sourceFile: OUR_FILE, compatConfig: { INSTANCE_SET: 'suppress-warning' } }}
      ${'a hook that a global mixin added'} | ${'OPTIONS_DESTROYED'} | ${{ __sourceFile: OUR_FILE }}
    `('returns null for $description', ({ key, definition }) => {
      expect(getOwnerFile(key, vmFor(definition), OUR_STACK)).toBeNull();
    });

    it('returns null when a dependency reads the property of our component', () => {
      const stack = stackFrom('node_modules/pinia/dist/pinia.mjs');

      expect(getOwnerFile('PRIVATE_APIS', vmFor({ __sourceFile: OUR_FILE }), stack)).toBeNull();
    });
  });

  describe('findReader', () => {
    it('skips Vue and the helpers that pass a warning on', () => {
      const stack = stackFrom(
        'node_modules/@vue/compat/dist/vue.cjs.js',
        'spec/frontend/__helpers__/console_watcher.js',
        'spec/frontend/__helpers__/vue_compat_warnings.js',
        OUR_FILE,
      );

      expect(findReader(stack)).toBe(OUR_FILE);
    });

    it('turns an absolute frame into a repository path', () => {
      const absolute = `${process.cwd()}/${OUR_FILE}`;

      expect(findReader(stackFrom(absolute))).toBe(OUR_FILE);
    });
  });

  describe('getStackOwner', () => {
    it('returns the file of our code that triggers the warning', () => {
      expect(getStackOwner('INSTANCE_CHILDREN', OUR_STACK, new Map([[OUR_FILE, {}]]))).toBe(
        OUR_FILE,
      );
    });

    it('returns null when the component of that file has a marker', () => {
      const components = new Map([
        [OUR_FILE, { compatConfig: { INSTANCE_CHILDREN: 'suppress-warning' } }],
      ]);

      expect(getStackOwner('INSTANCE_CHILDREN', OUR_STACK, components)).toBeNull();
    });

    it.each`
      reader
      ${GITLAB_UI_FILE}
      ${'spec/frontend/foo/components/foo_spec.js'}
      ${'app/assets/javascripts/foo/foo.js'}
    `('returns null when $reader triggers the warning', ({ reader }) => {
      expect(getStackOwner('INSTANCE_CHILDREN', stackFrom(reader), new Map())).toBeNull();
    });
  });

  describe('createCompatReporter', () => {
    const REPORT =
      `[Vue warn]: (deprecation INSTANCE_SET) in ${OUR_FILE}: vm.$set() has been removed.\n` +
      "Migrate it, or add `compatConfig: { INSTANCE_SET: 'suppress-warning' }` to the component.";
    let getStack;
    let warnHandler;
    let consoleIgnore;

    beforeEach(() => {
      jest.spyOn(console, 'warn').mockImplementation(() => {});
      getStack = () => OUR_STACK;
      ({ warnHandler, consoleIgnore } = createCompatReporter(['INSTANCE_SET'], {
        getStack: () => getStack(),
        components: new Map([[OUR_FILE, {}]]),
      }));
    });

    describe('warnHandler', () => {
      it('reports an enforced key that our component uses', () => {
        warnHandler(
          '(deprecation INSTANCE_SET) vm.$set() has been removed.',
          vmFor({ __sourceFile: OUR_FILE }),
          'at <Foo>',
        );

        expect(console.warn).toHaveBeenCalledWith(`${REPORT}\nat <Foo>`);
      });

      it('explains a repeated warning with the first full text', () => {
        warnHandler(
          '(deprecation INSTANCE_SET) vm.$set() has been removed.',
          vmFor({ __sourceFile: GITLAB_UI_FILE }),
          'at <GlButton>',
        );
        warnHandler(
          '(deprecation INSTANCE_SET) (2)',
          vmFor({ __sourceFile: OUR_FILE }),
          'at <Foo>',
        );

        expect(console.warn).toHaveBeenCalledTimes(1);
        expect(console.warn).toHaveBeenCalledWith(`${REPORT}\nat <Foo>`);
      });

      it('drops an enforced key that a dependency uses', () => {
        warnHandler(
          '(deprecation INSTANCE_SET) vm.$set() has been removed.',
          vmFor({ __sourceFile: GITLAB_UI_FILE }),
          'at <GlButton>',
        );

        expect(console.warn).not.toHaveBeenCalled();
      });

      it.each`
        description             | msg
        ${'a key not enforced'} | ${'(deprecation WATCH_ARRAY) "watch" option on an array value...'}
        ${'any other warning'}  | ${'Invalid prop: type check failed for prop "foo".'}
      `('keeps the default format for $description', ({ msg }) => {
        warnHandler(msg, vmFor({ __sourceFile: OUR_FILE }), 'at <Foo>');

        expect(console.warn).toHaveBeenCalledWith(`[Vue warn]: ${msg}`, '\n', 'at <Foo>');
      });
    });

    describe('when the console watcher throws on the first call', () => {
      beforeEach(() => {
        console.warn.mockRestore();
      });

      afterEach(() => {
        forgetConsoleCalls();
      });

      it('reports without throwing, so Vue does not swallow the report', () => {
        expect(global.jestConsoleWatcher.shouldThrowImmediately()).toBe(true);

        expect(() =>
          warnHandler(
            '(deprecation INSTANCE_SET) vm.$set() has been removed.',
            vmFor({ __sourceFile: OUR_FILE }),
            'at <Foo>',
          ),
        ).not.toThrow();
        expect(getConsoleCalls()).toEqual([{ method: 'warn', args: [`${REPORT}\nat <Foo>`] }]);
        expect(global.jestConsoleWatcher.shouldThrowImmediately()).toBe(true);
      });
    });

    describe('consoleIgnore', () => {
      const LOGGED = '[Vue warn]: (deprecation INSTANCE_SET) vm.$set() has been removed.';

      it('reports an enforced key that our code uses outside a component', () => {
        expect(consoleIgnore.test(LOGGED)).toBe(true);
        expect(console.warn).toHaveBeenCalledWith(REPORT);
      });

      it('ignores an enforced key that a dependency uses outside a component', () => {
        getStack = () => stackFrom(GITLAB_UI_FILE);

        expect(consoleIgnore.test(LOGGED)).toBe(true);
        expect(console.warn).not.toHaveBeenCalled();
      });

      it.each`
        description             | message
        ${'a key not enforced'} | ${'[Vue warn]: (deprecation WATCH_ARRAY) "watch" option...'}
        ${'a reported warning'} | ${`${REPORT}\nat <Foo>`}
      `('leaves $description to the console watcher', ({ message }) => {
        expect(consoleIgnore.test(message)).toBe(false);
        expect(console.warn).not.toHaveBeenCalled();
      });
    });
  });
});
