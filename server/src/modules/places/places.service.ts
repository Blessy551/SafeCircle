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
const FALLBACK_ENDPOINTS = ['https://overpass.kumi.systems/api/interpreter'];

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
// as a failure, so it is retried on another server and never cached as "no places".
async function queryOverpass(query: string): Promise<OverpassElement[]> {
  const endpoints = [env.OVERPASS_URL, ...FALLBACK_ENDPOINTS.filter((u) => u !== env.OVERPASS_URL)];
  let lastError = 'no response';

  for (const url of endpoints) {
    try {
      const res = await fetch(url, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
          'User-Agent': 'SafeCircle/1.0 (student safety app)',
          Accept: 'application/json',
        },
        body: `data=${encodeURIComponent(query)}`,
        signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
      });
      if (!res.ok) {
        lastError = `HTTP ${res.status}`;
        continue;
      }
      const json = (await res.json()) as { elements?: OverpassElement[]; remark?: string };
      if (json.remark && /error|timed out|out of memory/i.test(json.remark)) {
        lastError = json.remark;
        continue;
      }
      return json.elements ?? [];
    } catch (err) {
      lastError = err instanceof Error ? err.message : String(err);
    }
  }

  logger.warn({ lastError }, 'Overpass lookup failed');
  throw new AppError(
    502,
    'PLACES_UNAVAILABLE',
    'Could not load nearby places right now. Please try again in a moment.',
  );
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

  const cached = await PlacesCacheModel.findOne({
    geohashKey,
    type: input.type,
    fetchedAt: { $gt: cutoff },
  });

  // An empty cached list is never trusted: it may come from an older failed lookup.
  if (cached && cached.results.length > 0) {
    return { places: withDistance(cached.results), cached: true };
  }

  let items = toItems(
    await queryOverpass(buildOverpassQuery(input.lat, input.lng, input.type, input.radius)),
    input.type,
  );

  // Nothing close by (common in smaller areas): look wider once.
  if (items.length === 0 && input.radius < WIDER_RADIUS) {
    items = toItems(
      await queryOverpass(buildOverpassQuery(input.lat, input.lng, input.type, WIDER_RADIUS)),
      input.type,
    );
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
