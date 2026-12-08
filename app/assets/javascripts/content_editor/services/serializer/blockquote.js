import { containsEmptyParagraph, buffer, placeholder } from '../serialization_helpers';

function blockquote(state, node) {
  if (state.options.skipEmptyNodes) {
    if (!node.childCount || containsEmptyParagraph(node)) return;
  }

  const { multiline } = node.attrs;

  if (multiline) {
    const quotes = placeholder();
    const bufferedContent = buffer(state, () => {
      state.write(quotes);
      state.ensureNewLine();
      state.renderContent(node);
      state.ensureNewLine();
      state.write(quotes);
      state.closeBlock(node);
    });
    const numQuotes = Math.max(2, bufferedContent.match(/>>>+/g)?.[0]?.length || 0) + 1;

    state.append(bufferedContent.replaceAll(quotes, '>'.repeat(numQuotes)));
  } else {
    state.wrapBlock('> ', null, node, () => state.renderContent(node));
  }
}

export default blockquote;
