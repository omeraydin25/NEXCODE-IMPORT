import { builders } from 'prosemirror-test-builder';
import CodeBlockHighlight from '~/content_editor/extensions/code_block_highlight';
import HardBreak from '~/content_editor/extensions/hard_break';
import Heading from '~/content_editor/extensions/heading';
import { createTestEditor } from '../test_utils';

describe('content_editor/extensions/paragraph', () => {
  let tiptapEditor;
  let doc;
  let hardBreak;
  let codeBlock;
  let heading;
  let p;

  beforeEach(() => {
    tiptapEditor = createTestEditor({
      extensions: [HardBreak, CodeBlockHighlight, Heading],
    });

    ({ doc, hardBreak, codeBlock, heading, paragraph: p } = builders(tiptapEditor.schema));
  });

  describe('Shift-Enter shortcut', () => {
    describe('when the line break preference is disabled', () => {
      beforeEach(() => {
        window.gon.markdown_shift_enter_line_break = false;
      });

      it('inserts a new paragraph', async () => {
        const initialDoc = doc(p('hello'));
        const expectedDoc = doc(p('hello'), p(''));

        tiptapEditor.commands.setContent(initialDoc.toJSON());
        tiptapEditor.commands.keyboardShortcut('Shift-Enter');

        await Promise.resolve();

        expect(tiptapEditor.state.doc.toJSON()).toEqual(expectedDoc.toJSON());
      });
    });

    describe('when the line break preference is enabled', () => {
      beforeEach(() => {
        window.gon.markdown_shift_enter_line_break = true;
      });

      it('inserts a hard break', async () => {
        const initialDoc = doc(p('hello'));
        const expectedDoc = doc(p('hello', hardBreak()));

        tiptapEditor.commands.setContent(initialDoc.toJSON());
        tiptapEditor.commands.keyboardShortcut('Shift-Enter');

        await Promise.resolve();

        expect(tiptapEditor.state.doc.toJSON()).toEqual(expectedDoc.toJSON());
      });

      it('keeps the cursor inside a code block', async () => {
        const initialDoc = doc(codeBlock('hello'));
        const expectedDoc = doc(codeBlock('hello\n'));

        tiptapEditor.commands.setContent(initialDoc.toJSON());
        tiptapEditor.commands.keyboardShortcut('Shift-Enter');

        await Promise.resolve();

        expect(tiptapEditor.state.doc.toJSON()).toEqual(expectedDoc.toJSON());
      });

      it('splits a heading instead of inserting a hard break', async () => {
        const initialDoc = doc(heading({ level: 1 }, 'hello'));
        const expectedDoc = doc(heading({ level: 1 }, 'hello'), p());

        tiptapEditor.commands.setContent(initialDoc.toJSON());
        tiptapEditor.commands.keyboardShortcut('Shift-Enter');

        await Promise.resolve();

        expect(tiptapEditor.state.doc.toJSON()).toEqual(expectedDoc.toJSON());
      });
    });
  });
});
