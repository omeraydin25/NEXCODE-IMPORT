import getStateKey from 'ee/vue_merge_request_widget/stores/get_state_key';

describe('EE getStateKey', () => {
  it('returns geoSecondaryNode when isGeoSecondaryNode is true', () => {
    const bound = getStateKey.bind({ isGeoSecondaryNode: true });

    expect(bound()).toBe('geoSecondaryNode');
  });

  it('delegates to the CE getStateKey when isGeoSecondaryNode is false', () => {
    const bound = getStateKey.bind({
      isGeoSecondaryNode: false,
      commitsCount: 2,
      mergeabilityChecks: [],
    });

    expect(bound()).toBe('readyToMerge');
  });
});
