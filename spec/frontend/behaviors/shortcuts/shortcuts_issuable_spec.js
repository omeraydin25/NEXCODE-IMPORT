import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import ShortcutsIssuable from '~/behaviors/shortcuts/shortcuts_issuable';
import { Mousetrap } from '~/lib/mousetrap';
import {
  ISSUABLE_CHANGE_LABEL,
  ISSUABLE_COPY_REF,
  ISSUABLE_EDIT_DESCRIPTION,
  ISSUE_MR_CHANGE_ASSIGNEE,
  ISSUE_MR_CHANGE_MILESTONE,
  MR_COPY_SOURCE_BRANCH_NAME,
  TOGGLE_DETAIL_LAYOUT_SIDEBAR,
} from '~/behaviors/shortcuts/keybindings';
import Sidebar from '~/right_sidebar';

jest.mock('~/right_sidebar');
jest.mock('clipboard');

describe('ShortcutsIssuable', () => {
  const init = () => {
    const addAll = (shortcuts) => {
      shortcuts.forEach(([config, callback]) => {
        Mousetrap.bind(config.defaultKeys[0], callback);
      });
    };
    return new ShortcutsIssuable({ addAll });
  };

  beforeEach(() => {
    resetHTMLFixture();
    Mousetrap.reset();
  });

  describe('sidebars', () => {
    it.each`
      shortcut                     | sidebarName
      ${ISSUE_MR_CHANGE_ASSIGNEE}  | ${'assignee'}
      ${ISSUE_MR_CHANGE_MILESTONE} | ${'milestone'}
      ${ISSUABLE_CHANGE_LABEL}     | ${'labels'}
    `('opens $sidebarName sidebar on $shortcut.description hotkey', ({ shortcut, sidebarName }) => {
      setHTMLFixture(
        `<div class="block ${sidebarName}"><button class="shortcut-sidebar-dropdown-toggle"></button></div>`,
      );
      const clickSpy = jest.spyOn(
        document.querySelector(`.block.${sidebarName} .shortcut-sidebar-dropdown-toggle`),
        'click',
      );
      Sidebar.instance = new Sidebar();
      init();

      Mousetrap.trigger(shortcut.defaultKeys[0]);

      expect(Sidebar.instance.openDropdown).toHaveBeenCalledWith(sidebarName);
      jest.runAllTimers();
      expect(clickSpy).toHaveBeenCalled();
    });
  });

  it('clicks edit issue', () => {
    setHTMLFixture('<button class="js-issuable-edit"></button>');
    const clickSpy = jest.spyOn(document.querySelector('.js-issuable-edit'), 'click');
    init();
    Mousetrap.trigger(ISSUABLE_EDIT_DESCRIPTION.defaultKeys[0]);
    expect(clickSpy).toHaveBeenCalled();
  });

  it('does not throw on edit issue shortcut when there is no edit button', () => {
    init();
    expect(() => Mousetrap.trigger(ISSUABLE_EDIT_DESCRIPTION.defaultKeys[0])).not.toThrow();
  });

  it('clicks the sidebar toggle button on toggle sidebar shortcut', () => {
    setHTMLFixture('<button class="js-sidebar-toggle"></button>');
    const clickSpy = jest.spyOn(document.querySelector('.js-sidebar-toggle'), 'click');
    init();
    Mousetrap.trigger(TOGGLE_DETAIL_LAYOUT_SIDEBAR.defaultKeys[0]);
    expect(clickSpy).toHaveBeenCalled();
  });

  it('clicks the DetailLayout sidebar toggle instead when the page has one', () => {
    Element.prototype.checkVisibility = () => true;
    setHTMLFixture(`
      <button class="js-sidebar-toggle"></button>
      <div class="js-paneled-view">
        <button class="js-detail-layout-sidebar-toggle"></button>
        <div class="js-static-panel-inner"></div>
      </div>`);
    const sidebarToggleSpy = jest.spyOn(document.querySelector('.js-sidebar-toggle'), 'click');
    const layoutToggleSpy = jest.spyOn(
      document.querySelector('.js-detail-layout-sidebar-toggle'),
      'click',
    );
    init();

    Mousetrap.trigger(TOGGLE_DETAIL_LAYOUT_SIDEBAR.defaultKeys[0]);

    expect(layoutToggleSpy).toHaveBeenCalled();
    expect(sidebarToggleSpy).not.toHaveBeenCalled();
    delete Element.prototype.checkVisibility;
  });

  describe('copy', () => {
    it.each`
      shortcut                      | buttonClass                | buttonInstanceName
      ${MR_COPY_SOURCE_BRANCH_NAME} | ${'js-source-branch-copy'} | ${'branchInMemoryButton'}
      ${ISSUABLE_COPY_REF}          | ${'js-copy-reference'}     | ${'refInMemoryButton'}
    `('performs $shortcut.description', ({ shortcut, buttonClass, buttonInstanceName }) => {
      setHTMLFixture(`<button class="${buttonClass}" data-clipboard-text="foo"></button>`);
      const instance = init();
      const clickSpy = jest.fn();
      instance[buttonInstanceName].addEventListener('click', clickSpy);
      Mousetrap.trigger(shortcut.defaultKeys[0]);
      expect(instance[buttonInstanceName].dataset.clipboardText).toBe('foo');
      expect(clickSpy).toHaveBeenCalled();
    });
  });
});
