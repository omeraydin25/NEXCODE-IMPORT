import initAmbiguousRefModal from '~/vue_shared/components/ref/init_ambiguous_ref_modal';
import { setHTMLFixture } from 'helpers/fixtures';
import setWindowLocation from 'helpers/set_window_location_helper';

const generateFixture = (isAmbiguous) => {
  return `<div id="js-ambiguous-ref-modal" data-ambiguous="${isAmbiguous}" data-ref="main"></div>`;
};

let modal;

const init = ({ isAmbiguous, htmlFixture = generateFixture(isAmbiguous) }) => {
  setHTMLFixture(htmlFixture);
  modal = initAmbiguousRefModal();
};

describe('initAmbiguousRefModal', () => {
  describe('when the root element is present and the ref is ambiguous', () => {
    beforeEach(() => {
      init({ isAmbiguous: true });
    });

    it('inits the AmbiguousRefModal Vue component', () => {
      expect(Boolean(modal)).toBe(true);
    });
  });

  describe.each(['<div></div>', '', null])(
    'when the root element is missing (%s)',
    (htmlFixture) => {
      beforeEach(() => {
        init({ isAmbiguous: true, htmlFixture });
      });

      it('does not init the AmbiguousRefModal Vue component', () => {
        expect(Boolean(modal)).toBe(false);
      });
    },
  );

  describe('when the "ambiguous" data attribute is "false"', () => {
    beforeEach(() => {
      init({ isAmbiguous: false });
    });

    it('does not init the AmbiguousRefModal Vue component', () => {
      expect(Boolean(modal)).toBe(false);
    });
  });

  describe.each(['tags', 'heads'])('when the "ref_type" query param is %s', (refType) => {
    beforeEach(() => {
      setWindowLocation(`?ref_type=${refType}`);
      init({ isAmbiguous: true });
    });

    it('does not init the AmbiguousRefModal Vue component', () => {
      expect(Boolean(modal)).toBe(false);
    });
  });

  describe.each(['?', '?ref_type=', '?ref_type=other'])(
    'when the query string is "%s"',
    (search) => {
      beforeEach(() => {
        setWindowLocation(search);
        init({ isAmbiguous: true });
      });

      it('inits the AmbiguousRefModal Vue component', () => {
        expect(Boolean(modal)).toBe(true);
      });
    },
  );
});
