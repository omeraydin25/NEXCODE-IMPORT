import {
  declaredIncludeEntries,
  enclosingBlock,
  fieldAtPosition,
} from 'ee/ai/catalog/flow_editor/include_context';
import { FLOW_INCLUDE_BLOCKS } from './mock_data';

const lines = FLOW_INCLUDE_BLOCKS.split('\n');
const lineOf = (needle, nth = 0) =>
  lines.map((l, i) => (l.includes(needle) ? i : -1)).filter((i) => i >= 0)[nth];

describe('include_context', () => {
  describe('enclosingBlock', () => {
    it.each`
      needle                    | nth  | expected
      ${'item_id: "43"'}        | ${0} | ${'include'}
      ${'item_id: 47'}          | ${0} | ${'include'}
      ${'item_id: "*"'}         | ${0} | ${'include'}
      ${'item_id: "43"'}        | ${1} | ${'subagents'}
      ${'type: AgentComponent'} | ${0} | ${null}
      ${'environment:'}         | ${0} | ${null}
    `('finds $expected for "$needle" (occurrence $nth)', ({ needle, nth, expected }) => {
      expect(enclosingBlock(lines, lineOf(needle, nth))).toBe(expected);
    });

    it('finds the parent key when the sequence is flush with it', () => {
      const flush = 'include:\n- source: ai-catalog\n  item_id: "43"\n'.split('\n');

      expect(enclosingBlock(flush, 2)).toBe('include');
    });
  });

  describe('fieldAtPosition', () => {
    const at = (needle, nth, offsetInLine) =>
      fieldAtPosition(FLOW_INCLUDE_BLOCKS, {
        lineNumber: lineOf(needle, nth) + 1,
        column: offsetInLine,
      });

    it('describes a quoted value under include', () => {
      const line = lines[lineOf('item_id: "43"', 0)];
      const col = line.indexOf('"43"') + 2;

      expect(at('item_id: "43"', 0, col)).toEqual({
        block: 'include',
        valueStart: line.indexOf('"43"') + 2,
        valueEnd: line.indexOf('"43"') + 4,
        quoted: true,
        itemId: '43',
        source: 'ai-catalog',
      });
    });

    it('gives the source of a non-catalog entry', () => {
      const line = lines[lineOf('item_id: "*"', 0)];

      expect(at('item_id: "*"', 0, line.indexOf('"*"') + 2)).toMatchObject({ source: 'workspace' });
    });

    it('describes an unquoted value under include', () => {
      const line = lines[lineOf('item_id: 47', 0)];
      const col = line.indexOf('47') + 1;

      expect(at('item_id: 47', 0, col)).toMatchObject({
        block: 'include',
        quoted: false,
        source: 'ai-catalog',
      });
    });

    it('describes a value under subagents', () => {
      const line = lines[lineOf('item_id: "43"', 1)];

      expect(at('item_id: "43"', 1, line.indexOf('"43"') + 2)).toMatchObject({
        block: 'subagents',
        source: 'ai-catalog',
      });
    });

    it('returns null when the cursor is before the value', () => {
      expect(at('item_id: "43"', 0, 3)).toBeNull();
    });

    it('returns null on a line that is not item_id', () => {
      expect(at('item_type: agent', 0, 14)).toBeNull();
    });

    it('describes a value in a sequence flush with its parent key', () => {
      const text = 'include:\n- source: ai-catalog\n  item_id: "43"\n';

      expect(fieldAtPosition(text, { lineNumber: 3, column: 14 })).toEqual({
        block: 'include',
        valueStart: 13,
        valueEnd: 15,
        quoted: true,
        itemId: '43',
        source: 'ai-catalog',
      });
    });

    it('describes an empty value the user is about to type', () => {
      const text = 'include:\n  - source: ai-catalog\n    item_id: ""\n';

      expect(fieldAtPosition(text, { lineNumber: 3, column: 15 })).toEqual({
        block: 'include',
        valueStart: 15,
        valueEnd: 15,
        quoted: true,
        itemId: null,
        source: 'ai-catalog',
      });
    });
  });

  describe('fieldAtPosition for version', () => {
    const versionAt = (nth, offsetInLine) =>
      fieldAtPosition(
        FLOW_INCLUDE_BLOCKS,
        { lineNumber: lineOf('version: "1.1.0"', nth) + 1, column: offsetInLine },
        'version',
      );

    it('gives the item_id of the same entry under include', () => {
      const line = lines[lineOf('version: "1.1.0"', 0)];

      expect(versionAt(0, line.indexOf('"1.1.0"') + 2)).toMatchObject({
        block: 'include',
        quoted: true,
        itemId: '43',
      });
    });

    it('gives the item_id of the same entry under subagents', () => {
      const line = lines[lineOf('version: "1.1.0"', 1)];

      expect(versionAt(1, line.indexOf('"1.1.0"') + 2)).toMatchObject({
        block: 'subagents',
        itemId: '43',
      });
    });

    it('reads an unquoted version and reports it as such', () => {
      const text = 'include:\n  - source: ai-catalog\n    item_id: "7"\n    version: 2.0.0\n';

      expect(fieldAtPosition(text, { lineNumber: 4, column: 14 }, 'version')).toEqual({
        block: 'include',
        valueStart: 14,
        valueEnd: 19,
        quoted: false,
        itemId: '7',
        source: 'ai-catalog',
      });
    });

    it('is null for the top-level schema version', () => {
      expect(
        fieldAtPosition(FLOW_INCLUDE_BLOCKS, { lineNumber: 1, column: 11 }, 'version'),
      ).toBeNull();
    });
  });

  describe('declaredIncludeEntries', () => {
    it('lists the ai-catalog entries with their versions', () => {
      expect(declaredIncludeEntries(FLOW_INCLUDE_BLOCKS)).toEqual([
        { itemId: '43', version: '1.1.0' },
        { itemId: '47', version: null },
      ]);
    });

    it('is empty without an include block', () => {
      expect(declaredIncludeEntries('version: "v1"\ncomponents: []\n')).toEqual([]);
    });

    it('stops at the end of the include block', () => {
      const text =
        'include:\n  - source: ai-catalog\n    item_id: "1"\nother:\n  - source: ai-catalog\n    item_id: "2"\n';

      expect(declaredIncludeEntries(text)).toEqual([{ itemId: '1', version: null }]);
    });
  });
});
