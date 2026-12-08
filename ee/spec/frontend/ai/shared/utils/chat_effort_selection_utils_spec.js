import { getStorageValue, saveStorageValue } from '~/lib/utils/local_storage';
import { DUO_AGENTIC_CHAT_EFFORT_BY_MODEL_KEY, EFFORT_DEFAULT } from 'ee/ai/constants';
import {
  getSavedEffort,
  saveEffort,
  resolveEffort,
  effortLabel,
} from 'ee/ai/shared/utils/chat_effort_selection_utils';

jest.mock('~/lib/utils/local_storage', () => ({
  getStorageValue: jest.fn(),
  saveStorageValue: jest.fn(),
}));

describe('chat_effort_selection_utils', () => {
  const MODEL_REF = 'claude_sonnet_5_5';
  const MODEL = { ref: MODEL_REF, effortLevels: ['low', 'medium', 'high', 'max'] };

  afterEach(() => {
    jest.resetAllMocks();
  });

  describe('getSavedEffort', () => {
    it('returns the level stored for the model ref', () => {
      getStorageValue.mockReturnValueOnce({ exists: true, value: { [MODEL_REF]: 'high' } });

      expect(getSavedEffort(MODEL_REF)).toBe('high');
      expect(getStorageValue).toHaveBeenCalledWith(DUO_AGENTIC_CHAT_EFFORT_BY_MODEL_KEY);
    });

    it('returns null when nothing is stored for the model', () => {
      getStorageValue.mockReturnValueOnce({ exists: true, value: { other_model: 'low' } });

      expect(getSavedEffort(MODEL_REF)).toBeNull();
    });

    it('returns null when nothing is stored at all', () => {
      getStorageValue.mockReturnValueOnce({ exists: false });

      expect(getSavedEffort(MODEL_REF)).toBeNull();
    });

    it('returns null when storage throws', () => {
      getStorageValue.mockImplementationOnce(() => {
        throw new Error('blocked');
      });

      expect(getSavedEffort(MODEL_REF)).toBeNull();
    });
  });

  describe('saveEffort', () => {
    it('merges the level into the stored map and returns true', () => {
      getStorageValue.mockReturnValueOnce({ exists: true, value: { other_model: 'low' } });

      expect(saveEffort(MODEL_REF, 'medium')).toBe(true);
      expect(saveStorageValue).toHaveBeenCalledWith(DUO_AGENTIC_CHAT_EFFORT_BY_MODEL_KEY, {
        other_model: 'low',
        [MODEL_REF]: 'medium',
      });
    });

    it('drops the entry when the level is default', () => {
      getStorageValue.mockReturnValueOnce({
        exists: true,
        value: { other_model: 'low', [MODEL_REF]: 'high' },
      });

      saveEffort(MODEL_REF, EFFORT_DEFAULT);

      expect(saveStorageValue).toHaveBeenCalledWith(DUO_AGENTIC_CHAT_EFFORT_BY_MODEL_KEY, {
        other_model: 'low',
      });
    });

    it('returns false when storage throws', () => {
      getStorageValue.mockReturnValueOnce({ exists: false });
      saveStorageValue.mockImplementationOnce(() => {
        throw new Error('full');
      });

      expect(saveEffort(MODEL_REF, 'low')).toBe(false);
    });
  });

  describe('resolveEffort', () => {
    it('returns the saved level when the model lists it', () => {
      expect(resolveEffort({ model: MODEL, savedLevel: 'high' })).toBe('high');
    });

    it('returns default when the saved level is not in the model list', () => {
      expect(resolveEffort({ model: MODEL, savedLevel: 'xhigh' })).toBe(EFFORT_DEFAULT);
    });

    it('returns default when the model has no levels', () => {
      expect(
        resolveEffort({ model: { ref: MODEL_REF, effortLevels: [] }, savedLevel: 'low' }),
      ).toBe(EFFORT_DEFAULT);
    });

    it('returns default without a saved level', () => {
      expect(resolveEffort({ model: MODEL, savedLevel: null })).toBe(EFFORT_DEFAULT);
    });

    it('returns default without a model', () => {
      expect(resolveEffort({ model: null, savedLevel: 'low' })).toBe(EFFORT_DEFAULT);
    });
  });

  describe('effortLabel', () => {
    it.each([
      [EFFORT_DEFAULT, 'Default'],
      ['minimal', 'Minimal'],
      ['low', 'Low'],
      ['medium', 'Medium'],
      ['high', 'High'],
      ['xhigh', 'XHigh'],
      ['max', 'Max'],
    ])('labels %s as %s', (level, label) => {
      expect(effortLabel(level)).toBe(label);
    });

    it('falls back to the raw value for an unknown level', () => {
      expect(effortLabel('turbo')).toBe('turbo');
    });
  });
});
