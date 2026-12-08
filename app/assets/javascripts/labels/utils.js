import fuzzaldrinPlus from 'fuzzaldrin-plus';

// A Latin letter with any combining marks after it, like `É`, or `E` followed by U+0301.
const LATIN_LETTER = /\p{Script=Latin}\p{M}*/gu;
const NON_ASCII = /[^\p{ASCII}]/u;

const foldLetter = (letter) => letter.normalize('NFD').replace(/\p{M}/gu, '');

// Drops accents from Latin letters only, so `eco` matches `Éco` but `и` does not match `й`.
// Other scripts are left as they are, including Hangul syllables.
export const foldAccents = (text) => {
  const string = String(text);
  return NON_ASCII.test(string) ? string.replace(LATIN_LETTER, foldLetter) : string;
};

// Splits `text` around the first part that matches `query` ignoring case and Latin accents,
// such as ['', 'Éco', ''] for `eco`. Returns null when nothing matches.
export const splitAtFoldedMatch = (text, query) => {
  const string = String(text);
  const needle = foldAccents(query).toLocaleLowerCase();
  if (!needle) return null;

  // Fold letter by letter, so the match maps back to whole letters of `text`.
  const letters = string.match(/\p{Script=Latin}\p{M}*|[\s\S]/gu) || [];
  const folded = letters.map((letter) => foldAccents(letter).toLocaleLowerCase());
  const start = folded.join('').indexOf(needle);
  if (start < 0) return null;

  let foldedEnd = 0;
  let end = 0;
  let from = null;
  let to = null;
  letters.forEach((letter, i) => {
    foldedEnd += folded[i].length;
    end += letter.length;
    if (from === null && foldedEnd > start) from = end - letter.length;
    if (to === null && foldedEnd >= start + needle.length) to = end;
  });

  return [string.slice(0, from), string.slice(from, to), string.slice(to)];
};

// fuzzaldrin-plus favours a case-sensitive prefix (`ux` ranks `ux::research` above `UX`),
// so titles equal to the query move to the front: ignoring case, then ignoring accents too.
export const filterLabelsByTitle = (labels, query) => {
  const folded = labels.map((label) => ({ label, title: foldAccents(label.title) }));
  const matches = fuzzaldrinPlus
    .filter(folded, foldAccents(query), { key: 'title' })
    .map(({ label }) => label);
  const needle = query.trim().toLocaleLowerCase();
  const foldedNeedle = foldAccents(needle);
  const isExact = (label) => String(label.title).toLocaleLowerCase() === needle;
  const isFoldedExact = (label) => foldAccents(label.title).toLocaleLowerCase() === foldedNeedle;

  return [
    ...matches.filter((label) => isExact(label)),
    ...matches.filter((label) => !isExact(label) && isFoldedExact(label)),
    ...matches.filter((label) => !isFoldedExact(label)),
  ];
};
