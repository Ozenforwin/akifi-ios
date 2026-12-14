// «Every number in the answer came from a tool» — checked, not hoped for.
//
// The model is told to copy amounts, but a prompt is a request. This reads
// the numbers of a finished answer back and finds the ones no tool result,
// no message of the user and no situation line contains. The loop then asks
// once for a corrected answer.

/** Numbers written in a text, as plain values: «1 234,50 ₽» → 1234.5. */
export function numbersIn(text: string): number[] {
  const out: number[] = [];
  const re = /(?<![\p{L}\d.,-])\d{1,3}(?:[ \u00a0\u202f.,]\d{3})+(?:[.,]\d{1,2})?(?!\d)|\d+(?:[.,]\d+)?/gu;
  for (const m of text.match(re) ?? []) {
    out.push(parseNumber(m));
  }
  return out.filter(Number.isFinite);
}

function parseNumber(raw: string): number {
  let s = raw.replace(/[ \u00a0\u202f]/g, '');
  const last = Math.max(s.lastIndexOf('.'), s.lastIndexOf(','));
  if (last >= 0) {
    const decimals = s.length - last - 1;
    const grouped = decimals === 3 && /^\d{1,3}([.,]\d{3})+$/.test(s);
    s = grouped ? s.replace(/[.,]/g, '') : `${s.slice(0, last).replace(/[.,]/g, '')}.${s.slice(last + 1)}`;
  }
  return Number(s);
}

/**
 * Letters of a script that nothing the model read is written in: now and
 * then a small model slips a Chinese word into a Russian sentence («за这
 * период»).
 */
const FOREIGN = /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}\p{Script=Arabic}\p{Script=Thai}\p{Script=Hebrew}\p{Script=Devanagari}]+/gu;

export function strayLetters(answer: string, sources: string[]): string[] {
  const known = sources.join('\n');
  return [...new Set(answer.match(FOREIGN) ?? [])].filter((word) => !known.includes(word));
}

export function withoutStrayLetters(answer: string, sources: string[]): string {
  return strayLetters(answer, sources).reduce((text, word) => text.replaceAll(word, ''), answer).replace(/ {2,}/g, ' ');
}

const isYear = (n: number) => Number.isInteger(n) && n >= 1990 && n <= 2100;

/** «1,2 млн», «345 тыс.», «12k» → the spoken value and how rough it is. */
function spokenIn(text: string): Array<{ raw: string; value: number; tolerance: number }> {
  const out: Array<{ raw: string; value: number; tolerance: number }> = [];
  const re = /(\d+(?:[.,]\d+)?)\s*(тыс|тысяч|млн|миллион|thousand|million|mil\b|k\b|к\b|m\b)/giu;
  for (const m of text.matchAll(re)) {
    const unit = /^(млн|миллион|million|m$)/i.test(m[2]) ? 1e6 : 1e3;
    const decimals = (m[1].split(/[.,]/)[1] ?? '').length;
    out.push({ raw: m[0].trim(), value: Number(m[1].replace(',', '.')) * unit, tolerance: unit / 10 ** decimals });
  }
  return out;
}

/**
 * The answer's amounts that no source contains. Only numbers of 100 and up:
 * small ones are dates, counts and percentages, and a year is a year.
 */
export function ungrounded(answer: string, sources: string[]): string[] {
  const known = sources.flatMap(numbersIn);
  const has = (value: number, tolerance: number) => known.some((k) => Math.abs(k - value) <= tolerance);
  const spoken = spokenIn(answer);
  let rest = answer;
  const missing: string[] = [];
  for (const s of spoken) {
    rest = rest.replace(s.raw, ' ');
    if (!has(s.value, s.tolerance)) missing.push(s.raw);
  }
  for (const n of numbersIn(rest)) {
    if (n < 100 || isYear(n)) continue;
    // A tool writes roubles without kopecks and other currencies with them;
    // the model may round either way.
    if (!has(n, 1)) missing.push(String(n));
  }
  return [...new Set(missing)];
}
