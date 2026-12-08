export const MEDIA_PARAGRAPH_CLASS = 'md-media-paragraph';

// Embeds are swapped in later by render_iframe.js, so match the placeholder
const IFRAME_SELECTOR = '.js-render-iframe';

const isInsideIframe = (node) => Boolean(node.parentElement.closest(IFRAME_SELECTOR));

const countMedia = (paragraph) =>
  [...paragraph.querySelectorAll(`img, video, ${IFRAME_SELECTOR}`)].filter(
    (el) => !isInsideIframe(el),
  ).length;

const hasText = (paragraph) => {
  const walker = document.createTreeWalker(paragraph, NodeFilter.SHOW_TEXT);

  while (walker.nextNode()) {
    const node = walker.currentNode;
    if (node.textContent.trim() !== '' && !isInsideIframe(node)) return true;
  }

  return false;
};

/**
 * Mark paragraphs that hold a single image, video or iframe embed and no text.
 *
 * `.md-readable-width` (framework/typography.scss) lets these break out of the
 * text column. CSS can't tell them apart from text paragraphs with an inline
 * image, because selectors ignore text nodes.
 *
 * @param {Element[]} paragraphs - Direct `p` and `a` children of `.md-readable-width`.
 */
export default function markMediaParagraphs(paragraphs) {
  paragraphs.forEach((paragraph) => {
    if (countMedia(paragraph) !== 1) return;
    if (hasText(paragraph)) return;

    paragraph.classList.add(MEDIA_PARAGRAPH_CLASS);
  });
}
