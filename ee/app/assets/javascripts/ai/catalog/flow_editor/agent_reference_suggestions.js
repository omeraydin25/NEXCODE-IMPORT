import { languages } from 'monaco-editor';
import { sprintf, s__ } from '~/locale';
import {
  BLOCK_INCLUDE,
  BLOCK_SUBAGENTS,
  declaredIncludeEntries,
  fieldAtPosition,
  FIELD_ITEM_ID,
  FIELD_VERSION,
  SOURCE_AI_CATALOG,
} from './include_context';

const foreignSource = (context) =>
  context.block === BLOCK_INCLUDE && context.source != null && context.source !== SOURCE_AI_CATALOG;

function replacement(position, context, value) {
  const range = {
    startLineNumber: position.lineNumber,
    startColumn: context.valueStart,
    endLineNumber: position.lineNumber,
    endColumn: context.valueEnd,
  };
  return { range, insertText: context.quoted ? value : `"${value}"` };
}

function agentInfo(block, agent) {
  if (block === BLOCK_SUBAGENTS) return { detail: s__('AICatalog|Declared in include') };
  if (agent.version) {
    return {
      detail: agent.version,
      documentation: sprintf(s__('AICatalog|Latest released version: %{version}'), {
        version: agent.version,
      }),
    };
  }
  return { detail: s__('AICatalog|No released version') };
}

function versionInfo(block, index) {
  if (block === BLOCK_SUBAGENTS) return { detail: s__('AICatalog|Declared in include') };
  return index === 0 ? { detail: s__('AICatalog|Latest released') } : {};
}

export function itemIdSuggestions(text, position, agents) {
  const context = fieldAtPosition(text, position, FIELD_ITEM_ID);
  if (!context || foreignSource(context)) return null;

  const candidates =
    context.block === BLOCK_INCLUDE
      ? agents
      : declaredIncludeEntries(text).map(({ itemId }) => ({
          id: itemId,
          name: agents.find((agent) => agent.id === itemId)?.name,
        }));

  return candidates.map((agent) => ({
    label: agent.name ? `${agent.name} (${agent.id})` : agent.id,
    kind: languages.CompletionItemKind.Reference,
    ...agentInfo(context.block, agent),
    filterText: `${agent.id} ${agent.name ?? ''}`,
    ...replacement(position, context, agent.id),
  }));
}

export function versionSuggestions(text, position, agents) {
  const context = fieldAtPosition(text, position, FIELD_VERSION);
  if (!context || !context.itemId || foreignSource(context)) return null;

  let versions;
  if (context.block === BLOCK_INCLUDE) {
    versions = agents.find((agent) => agent.id === context.itemId)?.versions ?? [];
  } else {
    const declared = declaredIncludeEntries(text).find((entry) => entry.itemId === context.itemId);
    versions = declared?.version ? [declared.version] : [];
  }

  return versions.map((version, index) => ({
    label: version,
    kind: languages.CompletionItemKind.Value,
    ...versionInfo(context.block, index),
    sortText: String(index).padStart(3, '0'),
    ...replacement(position, context, version),
  }));
}
