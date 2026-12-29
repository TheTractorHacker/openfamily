// Pure helpers for the Leaflet components in leafletReact.tsx: they decide
// whether a prop really changed, so a re-render with equal values (pages build
// new arrays and objects every time) does not redraw anything on the map.

export type LatLngPair = [number, number];

export function sameLatLng(a: LatLngPair, b: LatLngPair): boolean {
  return a === b || (a[0] === b[0] && a[1] === b[1]);
}

export function samePath(a: LatLngPair[], b: LatLngPair[]): boolean {
  return a === b || (a.length === b.length && a.every((p, i) => sameLatLng(p, b[i]!)));
}

/** Shallow comparison of two option objects. */
export function sameOptions(a: object, b: object): boolean {
  if (a === b) return true;
  const x = a as Record<string, unknown>;
  const y = b as Record<string, unknown>;
  const keys = Object.keys(x);
  return keys.length === Object.keys(y).length && keys.every((k) => k in y && Object.is(x[k], y[k]));
}

/** Drops undefined values: Leaflet would let them overwrite its defaults. */
export function definedOnly<T extends object>(options: T): T {
  return Object.fromEntries(Object.entries(options).filter(([, v]) => v !== undefined)) as T;
}

export function classNames(className: string | undefined): string[] {
  return (className ?? "").split(/\s+/).filter(Boolean);
}
