import { formatMoney } from '../../_shared/utils.ts';

/**
 * An amount the model can copy into its answer as is: «12 345 ₽», with plain
 * spaces (Intl's no-break ones come back from models in every variety).
 */
export function money(value: number, currency: string, lang: string): string {
  const text = formatMoney(value, currency, lang).replace(/[\u00a0\u202f\u2009]/g, ' ');
  // Rounded down to nothing: «-0 ₽».
  return /^-[^1-9]*$/.test(text) ? text.replace('-', '') : text;
}

export function percent(part: number, whole: number): number | null {
  if (!whole) return null;
  return Math.round((part / whole) * 1000) / 10;
}

/** Case-, ё- and punctuation-blind comparison key. */
export function key(value: string): string {
  return value.toLowerCase().replace(/ё/g, 'е').replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
}

export interface Match {
  found: string[];
  missing: string[];
}

/**
 * Resolves the names the model asked for against the names that exist: an
 * exact match, else names that contain it or are contained in it. A name
 * that matches nothing is reported — never silently dropped, which would
 * turn «сколько на кафе» into the total of everything.
 */
export function matchNames(wanted: string[], existing: string[]): Match {
  const found = new Set<string>();
  const missing: string[] = [];
  for (const name of wanted) {
    const k = key(name);
    if (!k) continue;
    let hits = existing.filter((e) => key(e) === k);
    if (hits.length === 0 && k.length >= 3) {
      hits = existing.filter((e) => {
        const ek = key(e);
        return ek.includes(k) || (ek.length >= 3 && k.includes(ek));
      });
    }
    if (hits.length === 0) missing.push(name);
    hits.forEach((h) => found.add(h));
  }
  return { found: [...found], missing };
}
