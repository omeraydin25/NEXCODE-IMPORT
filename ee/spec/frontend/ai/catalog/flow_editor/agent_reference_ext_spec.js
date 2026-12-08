import { editor as monacoEditor, languages } from 'monaco-editor';
import {
  AgentReferenceExtension,
  AGENT_REFERENCE_DECORATION_CLASS,
} from 'ee/ai/catalog/flow_editor/agent_reference_ext';
import { AGENTS, FLOW_AGENT_REFERENCES } from './mock_data';

describe('AgentReferenceExtension', () => {
  let model;
  let instance;
  let extension;
  let completionProvider;
  let hoverProvider;
  let hoverDisposable;

  const lineOf = (needle, nth = 0) =>
    FLOW_AGENT_REFERENCES.split('\n')
      .map((l, i) => (l.includes(needle) ? i + 1 : -1))
      .filter((i) => i > 0)[nth];

  beforeEach(() => {
    model = monacoEditor.createModel(FLOW_AGENT_REFERENCES, 'yaml');
    const listeners = [];
    const disposeListeners = [];
    instance = {
      getModel: () => model,
      onDidChangeModelContent: (fn) => {
        listeners.push(fn);
        return { dispose: jest.fn() };
      },
      onDidDispose: (fn) => {
        disposeListeners.push(fn);
        return { dispose: jest.fn() };
      },
      fireDispose: () => disposeListeners.forEach((fn) => fn()),
      deltaDecorations: jest.fn((old, next) => next.map((_, i) => `d${i}`)),
      fireChange: () => listeners.forEach((fn) => fn()),
    };
    hoverDisposable = { dispose: jest.fn() };
    jest.spyOn(languages, 'registerCompletionItemProvider').mockImplementation((lang, p) => {
      completionProvider = p;
      return { dispose: jest.fn() };
    });
    jest.spyOn(languages, 'registerHoverProvider').mockImplementation((lang, p) => {
      hoverProvider = p;
      return hoverDisposable;
    });

    extension = new AgentReferenceExtension();
    extension.onSetup(instance, { getAgents: () => AGENTS });
    extension.onUse(instance);
  });

  afterEach(() => {
    model.dispose();
  });

  const complete = (lineNumber, column) =>
    completionProvider.provideCompletionItems(model, { lineNumber, column });

  describe('completion in include', () => {
    it('offers every agent the user can see, inserting the id', () => {
      const line = lineOf('item_id: "43"');
      const { suggestions } = complete(line, 15);

      expect(suggestions.map((s) => s.label)).toEqual(['Generator (43)', 'Interpreter (47)']);
      expect(suggestions.map((s) => s.insertText)).toEqual(['43', '47']);
      expect(suggestions[0].range).toMatchObject({ startColumn: 15, endColumn: 17 });
    });

    it('shows the latest released version, or that there is none', () => {
      const { suggestions } = complete(lineOf('item_id: "43"'), 15);

      expect(suggestions[0].detail).toBe('1.1.0');
      expect(suggestions[0].documentation).toBe('Latest released version: 1.1.0');
      expect(suggestions[1].detail).toBe('No released version');
      expect(suggestions[1].documentation).toBeUndefined();
    });

    it('adds the quotes when the value has none', () => {
      const line = FLOW_AGENT_REFERENCES.split('\n').findIndex((l) => /item_id: $/.test(l)) + 1;
      const { suggestions } = complete(line, 14);

      expect(suggestions[0].insertText).toBe('"43"');
    });

    it('offers nothing for an entry that is not from the AI Catalog', () => {
      expect(complete(lineOf('item_id: "7"'), 15).suggestions).toEqual([]);
    });
  });

  describe('completion of version', () => {
    it('offers the released versions of the entry agent under include, latest first', () => {
      const { suggestions } = complete(lineOf('version: "1.1.0"'), 15);

      expect(suggestions.map((s) => s.label)).toEqual(['1.1.0', '1.0.0']);
      expect(suggestions[0].detail).toBe('Latest released');
      expect(suggestions[0].insertText).toBe('1.1.0');
    });

    it('offers only the version include declares for that agent under subagents', () => {
      const { suggestions } = complete(lineOf('version: ""'), 19);

      expect(suggestions.map((s) => s.label)).toEqual(['1.1.0']);
      expect(suggestions[0].detail).toBe('Declared in include');
    });

    it('offers nothing for the top-level schema version', () => {
      expect(complete(1, 11).suggestions).toEqual([]);
    });
  });

  describe('completion in subagents', () => {
    it('offers only the entries include declares, with the name when known', () => {
      const line = lineOf('item_id: ""');
      const { suggestions } = complete(line, 19);

      expect(suggestions.map((s) => s.label)).toEqual(['Generator (43)', '99']);
      expect(suggestions[0].detail).toBe('Declared in include');
    });
  });

  it('offers nothing outside an item_id value', () => {
    expect(complete(lineOf('item_type: agent'), 10).suggestions).toEqual([]);
  });

  it('ignores other models', () => {
    const other = monacoEditor.createModel(FLOW_AGENT_REFERENCES, 'yaml');

    expect(completionProvider.provideCompletionItems(other, { lineNumber: 4, column: 15 })).toBe(
      null,
    );
    other.dispose();
  });

  describe('hover', () => {
    it('shows the agent name for a known id', () => {
      const hover = hoverProvider.provideHover(model, {
        lineNumber: lineOf('item_id: "43"'),
        column: 15,
      });

      expect(hover.contents[0].value).toBe('**Generator**');
    });

    it('escapes Markdown in the agent name', () => {
      extension.getAgents = () => [{ id: '43', name: 'Foo**bar [x](y)' }];

      const hover = hoverProvider.provideHover(model, {
        lineNumber: lineOf('item_id: "43"'),
        column: 15,
      });

      expect(hover.contents[0].value).toBe('**Foo\\*\\*bar \\[x\\]\\(y\\)**');
    });

    it('says when no agent matches', () => {
      const hover = hoverProvider.provideHover(model, {
        lineNumber: lineOf('item_id: "99"'),
        column: 15,
      });

      expect(hover.contents[0].value).toBe('No agent with this ID is visible to you.');
    });

    it('returns nothing for an entry that is not from the AI Catalog', () => {
      expect(
        hoverProvider.provideHover(model, { lineNumber: lineOf('item_id: "7"'), column: 15 }),
      ).toBeNull();
    });

    it('returns nothing outside an item_id value', () => {
      expect(hoverProvider.provideHover(model, { lineNumber: 1, column: 1 })).toBeNull();
    });

    it('ignores other models', () => {
      const other = monacoEditor.createModel(FLOW_AGENT_REFERENCES, 'yaml');

      expect(hoverProvider.provideHover(other, { lineNumber: 4, column: 15 })).toBe(null);
      other.dispose();
    });
  });

  describe('read-only', () => {
    it('registers the hover and the underline but no completion', () => {
      languages.registerCompletionItemProvider.mockClear();
      languages.registerHoverProvider.mockClear();
      instance.deltaDecorations.mockClear();

      const readOnlyExt = new AgentReferenceExtension();
      readOnlyExt.onSetup(instance, { getAgents: () => AGENTS, readOnly: true });
      readOnlyExt.onUse(instance);

      expect(languages.registerCompletionItemProvider).not.toHaveBeenCalled();
      expect(languages.registerHoverProvider).toHaveBeenCalledTimes(1);
      expect(instance.deltaDecorations).toHaveBeenCalledTimes(1);
    });
  });

  describe('teardown', () => {
    it('removes the hover provider when the editor is disposed', () => {
      instance.fireDispose();

      expect(hoverDisposable.dispose).toHaveBeenCalled();
    });

    it('removes the hover provider on unuse', () => {
      extension.onBeforeUnuse(instance);

      expect(hoverDisposable.dispose).toHaveBeenCalled();
    });
  });

  describe('decorations', () => {
    it('underlines each numeric item_id under include or subagents on use', () => {
      const [, ranges] = instance.deltaDecorations.mock.calls.at(-1);

      expect(ranges).toHaveLength(3);
      expect(ranges[0]).toMatchObject({
        range: { startLineNumber: lineOf('item_id: "43"'), startColumn: 15, endColumn: 17 },
        options: { inlineClassName: AGENT_REFERENCE_DECORATION_CLASS },
      });
    });

    it('recomputes when the content changes', () => {
      instance.deltaDecorations.mockClear();

      instance.fireChange();

      expect(instance.deltaDecorations).toHaveBeenCalledTimes(1);
    });

    it('clears them before unuse', () => {
      extension.onBeforeUnuse(instance);

      expect(instance.deltaDecorations).toHaveBeenLastCalledWith(expect.any(Array), []);
    });
  });
});
