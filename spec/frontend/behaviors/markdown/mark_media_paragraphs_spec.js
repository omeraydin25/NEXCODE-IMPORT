import { setHTMLFixture, resetHTMLFixture } from 'helpers/fixtures';
import markMediaParagraphs, {
  MEDIA_PARAGRAPH_CLASS,
} from '~/behaviors/markdown/mark_media_paragraphs';

describe('markMediaParagraphs', () => {
  const findParagraph = (id) => document.getElementById(id);

  beforeEach(() => {
    setHTMLFixture(`
      <div class="md md-readable-width">
        <p id="image"><a href="#"><img src="a.png"></a></p>
        <p id="wrapped-image"><span data-transparency-toggle="true"><a href="#"><img src="a.png"></a></span></p>
        <p id="video"><span class="media-container video-container"><video src="a.mp4"></video></span></p>
        <p id="iframe-placeholder"><span class="media-container iframe-container js-render-iframe"><a href="#">Watch on YouTube</a></span></p>
        <p id="rendered-iframe"><span class="media-container iframe-container js-render-iframe"><span><img src="icon.svg"><button>Load content</button><iframe src="#"></iframe></span></span></p>
        <p id="text-and-iframe">Watch <span class="media-container iframe-container js-render-iframe"><a href="#">this video</a></span></p>
        <p id="text-and-image">Click <a href="#"><img src="a.png"></a> to save</p>
        <p id="two-images"><a href="#"><img src="a.png"></a> <a href="#"><img src="b.png"></a></p>
        <p id="audio"><span class="media-container audio-container"><audio src="a.wav"></audio></span></p>
        <p id="text">Text only</p>
        <a id="linked-image" href="#"><img src="a.png"></a>
        <a id="text-link" href="#">Docs</a>
      </div>
    `);

    markMediaParagraphs([...document.querySelectorAll('.md-readable-width > :is(p, a)')]);
  });

  afterEach(() => {
    resetHTMLFixture();
  });

  it.each([
    'image',
    'wrapped-image',
    'video',
    'iframe-placeholder',
    'rendered-iframe',
    'linked-image',
  ])('marks a paragraph with only %s', (id) => {
    expect(findParagraph(id).classList).toContain(MEDIA_PARAGRAPH_CLASS);
  });

  it.each(['text-and-image', 'text-and-iframe', 'two-images', 'audio', 'text', 'text-link'])(
    'does not mark %s',
    (id) => {
      expect(findParagraph(id).classList).not.toContain(MEDIA_PARAGRAPH_CLASS);
    },
  );
});
