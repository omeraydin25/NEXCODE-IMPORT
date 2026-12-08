import { serialize, builders } from '../../serialization_utils';

const { paragraph, div, bold, italic, blockquote, bulletList, listItem } = builders;

it('correctly renders div', () => {
  expect(
    serialize(
      div(paragraph('just a paragraph in a div')),
      div(paragraph('just some ', bold('styled'), ' ', italic('content'), ' in a div')),
    ),
  ).toBe(
    '<div>just a paragraph in a div</div>\n<div>\n\njust some **styled** _content_ in a div\n\n</div>',
  );
});

describe('when the div holds inline content that needs escaping', () => {
  const escapedDiv = () => div(paragraph('a*b'));

  describe('at the top level', () => {
    it('renders the content as its own block', () => {
      expect(serialize(escapedDiv())).toBe('<div>\n\na\\*b\n</div>');
    });
  });

  describe('in a blockquote', () => {
    it('prefixes every line', () => {
      expect(serialize(blockquote(paragraph('before'), escapedDiv()))).toBe(
        '> before\n>\n> <div>\n>\n> a\\*b\n> </div>',
      );
    });
  });

  describe('in a list item', () => {
    it('indents every line', () => {
      expect(
        serialize(bulletList(listItem(paragraph('x'), escapedDiv()), listItem(paragraph('next')))),
      ).toBe('* x\n\n  <div>\n\n  a\\*b\n  </div>\n* next');
    });
  });
});
