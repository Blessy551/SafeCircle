import { env } from '../../config/env.js';
import { haversineMeters } from '../../lib/geo.js';
import { encodeGeohash } from '../../lib/geohash.js';
import { type CachedPlaceItem, PlacesCacheModel, type PlaceType } from './places.model.js';

const SEVEN_DAYS_MS = 7 * 24 * 60 * 60 * 1000;

function buildOverpassQuery(lat: number, lng: number, type: PlaceType, radius: number): string {
  let filter = '';
  if (type === 'police') {
    filter = `nwr["amenity"="police"](around:${radius},${lat},${lng});`;
  } else if (type === 'hospital') {
    filter = `nwr["amenity"~"hospital|clinic"](around:${radius},${lat},${lng});`;
  } else {
    filter = `nwr["shop"~"supermarket|convenience"](around:${radius},${lat},${lng});`;
  }
  return `[out:json][timeout:10];(${filter});out center 25;`;
}

export async function findNearbyPlaces(input: {
  lat: number;
  lng: number;
  type: PlaceType;
  radius: number;
}) {
  const geohashKey = encodeGeohash(input.lat, input.lng, 6);
  const cutoff = new Date(Date.now() - SEVEN_DAYS_MS);

  const cached = await PlacesCacheModel.findOne({
    geohashKey,
    type: input.type,
    fetchedAt: { $gt: cutoff },
  });

  if (cached) {
    return {
      places: cached.results.map((p) => ({
        ...p,
        distanceMeters: Math.round(haversineMeters({ lat: input.lat, lng: input.lng }, p)),
      })),
      cached: true,
    };
  }

  const query = buildOverpassQuery(input.lat, input.lng, input.type, input.radius);
  const res = await fetch(env.OVERPASS_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: `data=${encodeURIComponent(query)}`,
  });

  if (!res.ok) {
    return { places: [], cached: false };
  }

  const json = (await res.json()) as {
    elements?: Array<{
      id: number;
      type: string;
      lat?: number;
      lon?: number;
      center?: { lat: number; lon: number };
      tags?: Record<string, string>;
    }>;
  };

  const items: CachedPlaceItem[] = (json.elements ?? [])
    .map((el) => {
      const lat = el.lat ?? el.center?.lat;
      const lng = el.lon ?? el.center?.lon;
      if (lat === undefined || lng === undefined) return null;
      const openingHours = el.tags?.opening_hours ?? null;
      return {
        id: `${el.type}-${el.id}`,
        name: el.tags?.name || `Unnamed ${input.type}`,
        type: input.type,
        lat,
        lng,
        openingHours,
        hoursListed: Boolean(openingHours),
      };
    })
    .filter((item): item is CachedPlaceItem => item !== null);

  await PlacesCacheModel.findOneAndUpdate(
    { geohashKey, type: input.type },
    { $set: { results: items, fetchedAt: new Date() } },
    { upsert: true },
  );

  return {
    places: items.map((p) => ({
      ...p,
      distanceMeters: Math.round(haversineMeters({ lat: input.lat, lng: input.lng }, p)),
    })),
    cached: false,
  };
}
