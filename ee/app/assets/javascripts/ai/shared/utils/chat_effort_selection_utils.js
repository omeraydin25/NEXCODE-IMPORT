import { getStorageValue, saveStorageValue } from '~/lib/utils/local_storage';
import { s__ } from '~/locale';
import { DUO_AGENTIC_CHAT_EFFORT_BY_MODEL_KEY, EFFORT_DEFAULT } from 'ee/ai/constants';

// Levels are the providers' own names, so the labels are a display mapping only.
const EFFORT_LABELS = {
  [EFFORT_DEFAULT]: s__('DuoChat|Default'),
  minimal: s__('DuoChat|Minimal'),
  low: s__('DuoChat|Low'),
  medium: s__('DuoChat|Medium'),
  high: s__('DuoChat|High'),
  xhigh: s__('DuoChat|XHigh'),
  max: s__('DuoChat|Max'),
};

const readEffortByModel = () => {
  const { exists, value } = getStorageValue(DUO_AGENTIC_CHAT_EFFORT_BY_MODEL_KEY);

  return exists && value && typeof value === 'object' ? value : {};
};

// The last level picked for a model, keyed by model ref so switching models
// keeps each model's own choice.
export const getSavedEffort = (modelRef) => {
  try {
    return readEffortByModel()[modelRef] ?? null;
  } catch {
    return null;
  }
};

export const saveEffort = (modelRef, level) => {
  try {
    const { [modelRef]: previous, ...rest } = readEffortByModel();
    const next = level === EFFORT_DEFAULT ? rest : { ...rest, [modelRef]: level };

    saveStorageValue(DUO_AGENTIC_CHAT_EFFORT_BY_MODEL_KEY, next);
    return true;
  } catch {
    return false;
  }
};

// A saved level only applies while the model still lists it; otherwise Default.
export const resolveEffort = ({ model, savedLevel }) => {
  if (!model || !savedLevel) return EFFORT_DEFAULT;

  return model.effortLevels?.includes(savedLevel) ? savedLevel : EFFORT_DEFAULT;
};

export const effortLabel = (level) => EFFORT_LABELS[level] ?? level;
