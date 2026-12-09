import { env } from '../../config/env.js';
import { AppError } from '../../lib/errors.js';
import { logger } from '../../lib/logger.js';
import { haversineMeters } from '../../lib/geo.js';
import { encodeGeohash } from '../../lib/geohash.js';
import { type CachedPlaceItem, PlacesCacheModel, type PlaceType } from './places.model.js';

const SEVEN_DAYS_MS = 7 * 24 * 60 * 60 * 1000;

function buildOverpassQuery(lat: number, lng: number, type: PlaceType, radius: number): string {
  let filter = '';
  if (type === 'police') {
    filter = `nwr["amenity"="police"](around:${radius},${lat},${lng});`;
  } else if (type === 'hospital') {
    filter = `nwr["amenity"~"^(hospital|clinic)$"](around:${radius},${lat},${lng});`;
  } else {
    filter = `nwr["shop"~"^(supermarket|convenience|general|department_store|mall)$"](around:${radius},${lat},${lng});`;
  }
  return `[out:json][timeout:15];(${filter});out center 60;`;
}

const MAX_RESULTS = 25;
const WIDER_RADIUS = 5000;
const REQUEST_TIMEOUT_MS = 15_000;
// Public mirrors. Any one of them can be down or rate limiting at a given time.
const FALLBACK_ENDPOINTS = [
  'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
  'https://overpass.private.coffee/api/interpreter',
  'https://overpass.kumi.systems/api/interpreter',
];

type OverpassElement = {
  id: number;
  type: string;
  lat?: number;
  lon?: number;
  center?: { lat: number; lon: number };
  tags?: Record<string, string>;
};

// Overpass is a free public service. It rate-limits, times out, and sometimes answers
// 200 with an empty list plus a "remark" explaining the query failed. Treat all of that
// as a failure, so it is never cached as "no places". Servers are asked in a staggered
// race (raceHedged), so one slow or broken mirror does not stall the screen.
async function queryOne(url: string, query: string, signal: AbortSignal): Promise<OverpassElement[]> {
  const res = await fetch(url, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/x-www-form-urlencoded',
      'User-Agent': 'SafeCircle/1.0 (student safety app)',
      Accept: 'application/json',
    },
    body: `data=${encodeURIComponent(query)}`,
    signal: AbortSignal.any([signal, AbortSignal.timeout(REQUEST_TIMEOUT_MS)]),
  });
  if (!res.ok) throw new Error(`${url}: HTTP ${res.status}`);
  // Broken mirrors answer 200 with an HTML error page, which fails to parse here.
  let json: { elements?: OverpassElement[]; remark?: string };
  try {
    json = (await res.json()) as typeof json;
  } catch {
    throw new Error(`${url}: not JSON`);
  }
  if (json.remark && /error|timed out|out of memory/i.test(json.remark)) {
    throw new Error(`${url}: ${json.remark}`);
  }
  return json.elements ?? [];
}

const NOMINATIM_URL = 'https://nominatim.openstreetmap.org/search';
const NOMINATIM_TIMEOUT_MS = 6_000;
const NOMINATIM_KIND: Record<PlaceType, { amenity: string; keep: (cat: string, type: string) => boolean }> = {
  police: { amenity: 'police', keep: (_c, t) => t === 'police' },
  hospital: { amenity: 'hospital', keep: (_c, t) => t === 'hospital' || t === 'clinic' },
  shop: { amenity: 'supermarket', keep: (c) => c === 'shop' },
};
// Nominatim allows one request per second per app; results are cached, so this is rarely hit.
const NOMINATIM_SLOT_MS = 1100;
let nominatimNextSlot = 0;

/**
 * OpenStreetMap's search service. It usually answers in under a second, while a fresh
 * Overpass lookup can take 10 seconds or more. An empty answer counts as a failure so a
 * slower but complete Overpass answer can still win.
 */
async function queryNominatim(
  lat: number,
  lng: number,
  type: PlaceType,
  radius: number,
  signal: AbortSignal,
): Promise<OverpassElement[]> {
  // Queued behind the shared slot; meanwhile Overpass is already running, so a long
  // queue does not hold the answer up.
  const wait = nominatimNextSlot - Date.now();
  nominatimNextSlot = Math.max(Date.now(), nominatimNextSlot) + NOMINATIM_SLOT_MS;
  if (wait > 0) await new Promise((r) => setTimeout(r, wait));

  const dLat = radius / 111_320;
  const dLng = radius / (111_320 * Math.cos((lat * Math.PI) / 180));
  const kind = NOMINATIM_KIND[type];
  const params = new URLSearchParams({
    format: 'jsonv2',
    amenity: kind.amenity,
    viewbox: `${lng - dLng},${lat + dLat},${lng + dLng},${lat - dLat}`,
    bounded: '1',
    limit: '40',
    extratags: '1',
  });
  const res = await fetch(`${NOMINATIM_URL}?${params}`, {
    headers: { 'User-Agent': 'SafeCircle/1.0 (student safety app)', Accept: 'application/json' },
    signal: AbortSignal.any([signal, AbortSignal.timeout(NOMINATIM_TIMEOUT_MS)]),
  });
  if (!res.ok) throw new Error(`nominatim: HTTP ${res.status}`);
  const rows = (await res.json()) as Array<{
    osm_type: string;
    osm_id: number;
    lat: string;
    lon: string;
    name?: string;
    category: string;
    type: string;
    extratags?: Record<string, string> | null;
  }>;
  const elements = rows
    .filter((r) => kind.keep(r.category, r.type))
    .map((r) => ({
      id: r.osm_id,
      type: r.osm_type,
      lat: Number(r.lat),
      lon: Number(r.lon),
      tags: { ...(r.extratags ?? {}), ...(r.name ? { name: r.name } : {}) },
    }));
  if (elements.length === 0) throw new Error('nominatim: no results');
  return elements;
}

// The next server is asked only if no answer came within this long, or one failed.
const HEDGE_MS = 2_500;

/**
 * Starts [initial] tasks at once, then one more each time a task fails or [hedgeMs]
 * passes with no answer. The first success wins. Compared with asking every server at
 * once, the usual case costs two requests, so the public mirrors do not start
 * rate limiting this server.
 */
export function raceHedged<T>(
  tasks: Array<() => Promise<T>>,
  opts: { initial: number; hedgeMs: number },
): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    if (tasks.length === 0) {
      reject(new AggregateError([], 'Nothing to ask'));
      return;
    }
    const errors: unknown[] = [];
    let next = 0;
    let failed = 0;
    let done = false;
    let timer: NodeJS.Timeout | undefined;

    const launch = (): void => {
      if (done || next >= tasks.length) return;
      const task = tasks[next++]!;
      if (timer) clearTimeout(timer);
      timer = next < tasks.length ? setTimeout(launch, opts.hedgeMs) : undefined;
      Promise.resolve()
        .then(task)
        .then(
          (value) => {
            if (done) return;
            done = true;
            if (timer) clearTimeout(timer);
            resolve(value);
          },
          (err: unknown) => {
            errors.push(err);
            failed++;
            if (done) return;
            if (failed === tasks.length) {
              done = true;
              if (timer) clearTimeout(timer);
              reject(new AggregateError(errors, 'Every lookup failed'));
            } else {
              launch();
            }
          },
        );
    };
    for (let i = 0; i < Math.min(opts.initial, tasks.length); i++) launch();
  });
}

async function queryOverpass(
  query: string,
  extra: (signal: AbortSignal) => Promise<OverpassElement[]>,
): Promise<OverpassElement[]> {
  const endpoints = [env.OVERPASS_URL, ...FALLBACK_ENDPOINTS.filter((u) => u !== env.OVERPASS_URL)];
  const controller = new AbortController();
  try {
    // The fast search service and the main Overpass server start together; the
    // mirrors only join if both are slow or failing.
    return await raceHedged(
      [() => extra(controller.signal), ...endpoints.map((url) => () => queryOne(url, query, controller.signal))],
      { initial: 2, hedgeMs: HEDGE_MS },
    );
  } catch (err) {
    const errors = err instanceof AggregateError ? err.errors.map((e) => String(e?.message ?? e)) : [String(err)];
    logger.warn({ errors }, 'Overpass lookup failed');
    throw new AppError(
      502,
      'PLACES_UNAVAILABLE',
      'Could not load nearby places right now. Please try again in a moment.',
    );
  } finally {
    controller.abort();
  }
}

function toItems(elements: OverpassElement[], type: PlaceType): CachedPlaceItem[] {
  return elements
    .map((el) => {
      const lat = el.lat ?? el.center?.lat;
      const lng = el.lon ?? el.center?.lon;
      if (lat === undefined || lng === undefined) return null;
      const openingHours = el.tags?.opening_hours ?? null;
      return {
        id: `${el.type}-${el.id}`,
        name: el.tags?.name || el.tags?.['name:en'] || `Unnamed ${type}`,
        type,
        lat,
        lng,
        openingHours,
        hoursListed: Boolean(openingHours),
      };
    })
    .filter((item): item is CachedPlaceItem => item !== null);
}

export async function findNearbyPlaces(input: {
  lat: number;
  lng: number;
  type: PlaceType;
  radius: number;
}) {
  const geohashKey = encodeGeohash(input.lat, input.lng, 6);
  const cutoff = new Date(Date.now() - SEVEN_DAYS_MS);
  const origin = { lat: input.lat, lng: input.lng };

  const withDistance = (items: CachedPlaceItem[]) =>
    items
      .map((p) => ({ ...p, distanceMeters: Math.round(haversineMeters(origin, p)) }))
      .sort((a, b) => a.distanceMeters - b.distanceMeters)
      .slice(0, MAX_RESULTS);

  const cached = await PlacesCacheModel.findOne({ geohashKey, type: input.type });

  // An empty cached list is never trusted: it may come from an older failed lookup.
  if (cached && cached.results.length > 0 && cached.fetchedAt > cutoff) {
    return { places: withDistance(cached.results), cached: true };
  }

  let items: CachedPlaceItem[];
  try {
    const lookup = (radius: number) =>
      queryOverpass(buildOverpassQuery(input.lat, input.lng, input.type, radius), (signal) =>
        queryNominatim(input.lat, input.lng, input.type, radius, signal),
      );
    items = toItems(await lookup(input.radius), input.type);

    // Nothing close by (common in smaller areas): look wider once.
    if (items.length === 0 && input.radius < WIDER_RADIUS) {
      items = toItems(await lookup(WIDER_RADIUS), input.type);
    }
  } catch (err) {
    // Map servers down: an older list of police stations and hospitals beats nothing.
    if (cached && cached.results.length > 0) {
      return { places: withDistance(cached.results), cached: true };
    }
    throw err;
  }

  if (items.length > 0) {
    await PlacesCacheModel.findOneAndUpdate(
      { geohashKey, type: input.type },
      { $set: { results: items, fetchedAt: new Date() } },
      { upsert: true },
    );
  }

  return { places: withDistance(items), cached: false };
}
