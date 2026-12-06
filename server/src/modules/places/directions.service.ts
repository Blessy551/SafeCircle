import { AppError } from '../../lib/errors.js';
import { logger } from '../../lib/logger.js';

// Destination search and walking routes for the start-trip map. Both come from free
// OpenStreetMap services: Photon is built for search-as-you-type, and the FOSSGIS
// router has a real walking profile. The app never calls them directly.
const PHOTON_URL = 'https://photon.komoot.io';
const FOOT_ROUTER_URL = 'https://routing.openstreetmap.de/routed-foot/route/v1/driving';
const TIMEOUT_MS = 6_000;
const HEADERS = { 'User-Agent': 'SafeCircle/1.0 (student safety app)', Accept: 'application/json' };

export interface PlaceSuggestion {
  name: string;
  detail: string;
  lat: number;
  lng: number;
}

type PhotonFeature = {
  geometry: { coordinates: [number, number] };
  properties: Record<string, string | undefined>;
};

function toSuggestion(f: PhotonFeature): PlaceSuggestion {
  const p = f.properties;
  const street = [p.housenumber, p.street].filter(Boolean).join(' ');
  const name = p.name || street || p.locality || p.city || 'Dropped pin';
  const detail = [p.name ? street : '', p.locality ?? p.district, p.city, p.state]
    .filter((v, i, all) => v && v !== name && all.indexOf(v) === i)
    .join(', ');
  return { name, detail, lat: f.geometry.coordinates[1], lng: f.geometry.coordinates[0] };
}

async function getJson<T>(url: string, what: string): Promise<T> {
  try {
    const res = await fetch(url, { headers: HEADERS, signal: AbortSignal.timeout(TIMEOUT_MS) });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    return (await res.json()) as T;
  } catch (err) {
    logger.warn({ err: String(err), what }, 'Map service lookup failed');
    throw new AppError(502, 'MAP_UNAVAILABLE', 'Map search is not answering right now. Tap the map to place the pin instead.');
  }
}

export async function searchPlaces(input: { q: string; lat?: number; lng?: number }): Promise<PlaceSuggestion[]> {
  const params = new URLSearchParams({ q: input.q, limit: '6', lang: 'en' });
  // Bias results towards the person, like any maps app.
  if (input.lat !== undefined && input.lng !== undefined) {
    params.set('lat', String(input.lat));
    params.set('lon', String(input.lng));
  }
  const json = await getJson<{ features?: PhotonFeature[] }>(`${PHOTON_URL}/api/?${params}`, 'search');
  return (json.features ?? []).map(toSuggestion);
}

export async function reverseGeocode(input: { lat: number; lng: number }): Promise<PlaceSuggestion | null> {
  const params = new URLSearchParams({ lat: String(input.lat), lon: String(input.lng), limit: '1', lang: 'en' });
  const json = await getJson<{ features?: PhotonFeature[] }>(`${PHOTON_URL}/reverse?${params}`, 'reverse');
  const first = json.features?.[0];
  return first ? { ...toSuggestion(first), lat: input.lat, lng: input.lng } : null;
}

export async function walkingRoute(input: { fromLat: number; fromLng: number; toLat: number; toLng: number }) {
  const coords = `${input.fromLng},${input.fromLat};${input.toLng},${input.toLat}`;
  const json = await getJson<{
    routes?: Array<{ distance: number; duration: number; geometry: { coordinates: [number, number][] } }>;
  }>(`${FOOT_ROUTER_URL}/${coords}?overview=full&geometries=geojson`, 'route');
  const route = json.routes?.[0];
  if (!route) throw new AppError(404, 'NO_ROUTE', 'No walking route found. The pin is still saved.');
  return {
    distanceMeters: Math.round(route.distance),
    durationMinutes: Math.max(1, Math.round(route.duration / 60)),
    path: route.geometry.coordinates.map(([lng, lat]) => ({ lat, lng })),
  };
}
