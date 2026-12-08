import { handleIssuablePopoverMount } from '~/issuable/popover';
import { unmountVueApp } from '~/lib/utils/vue3compat/init_vue_app';
import { mountIssuablePopover } from '~/mfe_loader/issuable_popover';

jest.mock('~/lib/graphql');
jest.mock('~/issuable/popover');
jest.mock('~/lib/utils/vue3compat/init_vue_app');

describe('mountIssuablePopover', () => {
  const target = document.createElement('a');
  const cancel = () => {};
  const options = { target, referenceType: 'issue', namespacePath: 'group/project', iid: '1' };

  beforeEach(() => {
    handleIssuablePopoverMount.mockReturnValue(cancel);
  });

  it("mounts the popover with this page's Apollo provider and returns its cancel", () => {
    expect(mountIssuablePopover({ ...options, onMount: jest.fn() })).toBe(cancel);

    expect(handleIssuablePopoverMount).toHaveBeenCalledWith({
      ...options,
      apolloProvider: expect.any(Object),
      onMount: expect.any(Function),
    });
  });

  it('creates the Apollo provider once', () => {
    mountIssuablePopover(options);
    mountIssuablePopover(options);

    const [[first], [second]] = handleIssuablePopoverMount.mock.calls;

    expect(second.apolloProvider).toBe(first.apolloProvider);
  });

  it('hands onMount a teardown that unmounts the popover app', () => {
    const onMount = jest.fn();
    const popover = {};

    mountIssuablePopover({ ...options, onMount });
    handleIssuablePopoverMount.mock.calls[0][0].onMount(popover);
    const [[teardown]] = onMount.mock.calls;

    expect(unmountVueApp).not.toHaveBeenCalled();

    teardown();

    expect(unmountVueApp).toHaveBeenCalledWith(popover);
  });

  it('accepts a call without onMount', () => {
    mountIssuablePopover(options);

    expect(() => handleIssuablePopoverMount.mock.calls[0][0].onMount({})).not.toThrow();
  });
});
