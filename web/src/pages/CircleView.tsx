import { useCallback, useEffect, useRef, useState } from 'react';
import { useParams } from 'react-router-dom';
import { io, type Socket } from 'socket.io-client';
import {
  Circle,
  CircleMarker,
  MapContainer,
  Polyline,
  TileLayer,
  Tooltip,
  useMap,
  useMapEvents,
} from 'react-leaflet';
import { latLng, type Map as LeafletMap } from 'leaflet';
import 'leaflet/dist/leaflet.css';
import {
  AlertTriangle,
  CheckCircle2,
  Clock,
  LocateFixed,
  Lock,
  MapPin,
  Minus,
  Navigation,
  Plus,
  RefreshCw,
} from 'lucide-react';

const TRAVEL_TEXT = {
  walk: 'Travelling on foot',
  two_wheeler: 'Travelling by two-wheeler',
  car: 'Travelling by car',
  bus: 'Travelling by bus',
};

interface ShareViewData {
  trip: {
    id: string;
    userName: string;
    status: 'active' | 'checkin_due' | 'alert' | 'sos' | 'arrived' | 'cancelled' | 'expired';
    statusLabel: string;
    /** The duress PIN was used: nobody should call the traveller. */
    silent?: boolean;
    emergency?: boolean;
    /** Null when the trip was started without a destination. */
    destination: { lat: number; lng: number; label: string } | null;
    travelMode?: keyof typeof TRAVEL_TEXT | null;
    expectedArrival: string | null;
    startedAt: string;
    updatedAt: string;
  };
  lastLocation: {
    lat: number;
    lng: number;
    accuracy?: number;
    ts: string;
  } | null;
  route: Array<{ lat: number; lng: number; ts: string; accuracy?: number }>;
  acks: Ack[];
  role: 'watcher' | 'responder';
  contactName: string;
  /** Who this link is for; matches an ack's contactId when the response is the viewer's own. */
  viewerId?: string;
  lastOpenedAt: string;
}

/** A move shorter than this, or shorter than the fixes' own accuracy, is GPS noise, not travel. */
const MIN_ROUTE_STEP_METRES = 10;

/**
 * A fix joins the line only once it is farther from the line's last point than either fix's
 * accuracy, so a phone standing still does not scribble back and forth around itself.
 */
function routeSegments(route: ShareViewData['route']) {
  const lines: [number, number][][] = [];
  let line: [number, number][] | undefined;
  let anchor: ShareViewData['route'][number] | undefined;
  for (let i = 0; i < route.length; i++) {
    const a = route[i - 1], b = route[i];
    if ((b.accuracy ?? 0) > 100) {
      anchor = line = undefined;
      continue;
    }
    const seconds = a ? (Date.parse(b.ts) - Date.parse(a.ts)) / 1000 : 0;
    const metres = a ? latLng(a.lat, a.lng).distanceTo(latLng(b.lat, b.lng)) : 0;
    if (!a || !anchor || Math.abs(a.lng - b.lng) > 180 || metres > 500 ||
        !(seconds > 0 && seconds <= 90) || metres > 80 + 65 * seconds) {
      anchor = b;
      line = undefined;
      continue;
    }
    const noise = Math.max(MIN_ROUTE_STEP_METRES, anchor.accuracy ?? 0, b.accuracy ?? 0);
    if (latLng(anchor.lat, anchor.lng).distanceTo(latLng(b.lat, b.lng)) < noise) continue;
    if (!line) {
      line = [[anchor.lat, anchor.lng]];
      lines.push(line);
    }
    line.push([b.lat, b.lng]);
    anchor = b;
  }
  return lines;
}

type AckKind = 'on_my_way' | 'checking' | 'reached';
type Ack = { contactId: string; contactName: string; kind?: AckKind; at: string };

/** "Meera is on the way", "Meera is checking on Ananya", "Meera has reached Ananya". */
export function ackText(ack: Ack, travellerName: string): string {
  switch (ack.kind) {
    case 'checking':
      return `${ack.contactName} is checking on ${travellerName}`;
    case 'reached':
      return `${ack.contactName} has reached ${travellerName}`;
    default:
      return `${ack.contactName} is on the way`;
  }
}

/** The viewer's own response, said back to them. */
function myAckText(kind: AckKind | undefined, travellerName: string): string {
  if (kind === 'checking') return `You are checking on ${travellerName}`;
  if (kind === 'reached') return `You have reached ${travellerName}`;
  return 'You are on the way';
}

type ScreenState =
  | { kind: 'loading' }
  | { kind: 'pin'; message: string; locked: boolean }
  | { kind: 'expired'; message: string }
  | { kind: 'revoked'; message: string }
  | { kind: 'error'; message: string }
  | { kind: 'ready'; data: ShareViewData };

const API_BASE = import.meta.env.VITE_API_BASE_URL ?? '/api';
const SOCKET_URL = import.meta.env.VITE_SOCKET_URL ?? '';

function formatRelativeTime(iso: string): string {
  const diffSec = Math.max(0, Math.floor((Date.now() - Date.parse(iso)) / 1000));
  if (diffSec < 10) return 'just now';
  if (diffSec < 60) return `${diffSec} seconds ago`;
  const mins = Math.floor(diffSec / 60);
  if (mins === 1) return '1 minute ago';
  if (mins < 60) return `${mins} minutes ago`;
  const hrs = Math.floor(mins / 60);
  return hrs === 1 ? '1 hour ago' : `${hrs} hours ago`;
}

/** Keeps the map on the latest position, but only while the viewer has not panned away. */
function FollowMap({ lat, lng, following }: { lat: number; lng: number; following: boolean }) {
  const map = useMap();
  useEffect(() => {
    if (following) map.setView([lat, lng], map.getZoom());
  }, [lat, lng, following, map]);
  return null;
}

/** A drag by the viewer stops auto-follow so live updates never snap the map back mid-pan. */
function StopFollowOnDrag({ onDrag }: { onDrag: () => void }) {
  useMapEvents({ dragstart: onDrag });
  return null;
}

export function CircleView() {
  const { token = '' } = useParams();
  const [pin, setPin] = useState('');
  const [submittedPin, setSubmittedPin] = useState('');
  const [screen, setScreen] = useState<ScreenState>({ kind: 'loading' });
  // True while a user-started load (PIN unlock or Try again) is in flight.
  const [requestPending, setRequestPending] = useState(false);
  const [ackSending, setAckSending] = useState(false);
  const [ackError, setAckError] = useState<string | null>(null);
  const [socketConnected, setSocketConnected] = useState(false);
  const [map, setMap] = useState<LeafletMap | null>(null);
  const [tileAttempt, setTileAttempt] = useState(0);
  const [tileError, setTileError] = useState(false);
  const [following, setFollowing] = useState(true);
  // Refreshes that failed since the last good one. Also re-renders, so "x ago" keeps counting.
  const [failedRefreshes, setFailedRefreshes] = useState(0);
  const viewRevision = useRef(0);
  const socketRef = useRef<Socket | null>(null);
  const stopFollowing = useCallback(() => setFollowing(false), []);

  const fetchShareView = useCallback(
    async (pinValue: string) => {
      const revision = ++viewRevision.current;
      // A passing network or server problem must not take away a map that is already on screen.
      const showTransientError = (message: string) => {
        setFailedRefreshes((n) => n + 1);
        setScreen((prev) => (prev.kind === 'ready' ? prev : { kind: 'error', message }));
      };
      try {
        const headers: Record<string, string> = {};
        if (pinValue) {
          headers['x-share-pin'] = pinValue;
        }
        const res = await fetch(`${API_BASE}/share/${encodeURIComponent(token)}`, {
          headers,
        });
        const body = await res.json();
        if (revision !== viewRevision.current) return;

        if (res.ok) {
          const snapshot = body as ShareViewData;
          setFailedRefreshes(0);
          setScreen(prev => {
            if (prev.kind === 'ready' && prev.data.trip.id === snapshot.trip.id && prev.data.lastLocation &&
                (!snapshot.lastLocation || Date.parse(prev.data.lastLocation.ts) > Date.parse(snapshot.lastLocation.ts))) {
              return { kind: 'ready', data: { ...snapshot, lastLocation: prev.data.lastLocation, route: prev.data.route } };
            }
            return { kind: 'ready', data: snapshot };
          });
          return;
        }

        const code = body?.error?.code as string | undefined;
        const message =
          (body?.error?.message as string | undefined) ?? 'Unable to load this trip.';

        if (code === 'PIN_REQUIRED' || code === 'INVALID_PIN') {
          setScreen({ kind: 'pin', message, locked: false });
        } else if (code === 'PIN_LOCKED') {
          setScreen({ kind: 'pin', message, locked: true });
        } else if (code === 'LINK_EXPIRED') {
          setScreen({ kind: 'expired', message });
        } else if (code === 'LINK_REVOKED') {
          setScreen({ kind: 'revoked', message });
        } else if (res.status === 429 || res.status >= 500) {
          showTransientError(message);
        } else {
          setScreen({ kind: 'error', message });
        }
      } catch {
        if (revision !== viewRevision.current) return;
        showTransientError('Unable to reach Cove. Check your internet connection and try again.');
      }
    },
    [token],
  );

  useEffect(() => {
    // The first load runs here. Later PIN changes are loaded by handlePinSubmit.
    setScreen({ kind: 'loading' });
    void fetchShareView('');
    return () => { viewRevision.current++; };
  }, [fetchShareView]);

  // Socket.IO live updates + 10s polling fallback
  useEffect(() => {
    if (screen.kind !== 'ready') return;

    const socket = io(SOCKET_URL || undefined, {
      transports: ['websocket', 'polling'],
    });
    socketRef.current = socket;

    // Live only once the server confirms the join; until then the 10 s polling keeps going.
    let reconnecting = false;
    socket.on('connect', () => {
      socket.emit(
        'join_trip',
        { shareToken: token, pin: submittedPin || undefined },
        (res: { ok: boolean; code?: string } | undefined) => {
          if (socketRef.current !== socket || !socket.connected) return;
          setSocketConnected(res?.ok === true);
          if (res?.ok && reconnecting) void fetchShareView(submittedPin);
          reconnecting = true;
        },
      );
    });

    socket.on('disconnect', () => {
      setSocketConnected(false);
    });

    socket.on(
      'location',
      (loc: { lat: number; lng: number; accuracy: number; ts: string }) => {
        setScreen((prev) => {
          if (prev.kind !== 'ready') return prev;
          // Never move the marker back to an older fix.
          const shown = prev.data.lastLocation;
          if (shown && Date.parse(loc.ts) <= Date.parse(shown.ts)) return prev;
          return {
            kind: 'ready',
            data: {
              ...prev.data,
              lastLocation: loc,
              route: [...prev.data.route, loc].slice(-500),
              trip: { ...prev.data.trip, updatedAt: loc.ts },
            },
          };
        });
      },
    );

    socket.on(
      'status',
      (st: { state: ShareViewData['trip']['status']; label: string; silent?: boolean; updatedAt: string }) => {
        // A late poll cannot restore a resolved SOS or reopen an ended trip.
        viewRevision.current++;
        if (st.state === 'arrived' || st.state === 'cancelled' || st.state === 'expired') {
          setScreen({
            kind: 'expired',
            message: 'This trip has ended. Thank you for following along.',
          });
          return;
        }
        setScreen((prev) => {
          if (prev.kind !== 'ready') return prev;
          return {
            kind: 'ready',
            data: {
              ...prev.data,
              // The answers were to an SOS that is now stopped.
              acks: prev.data.trip.status === 'sos' && st.state !== 'sos' ? [] : prev.data.acks,
              trip: {
                ...prev.data.trip,
                status: st.state,
                statusLabel: st.label,
                silent: st.silent ?? false,
                updatedAt: st.updatedAt,
              },
            },
          };
        });
      },
    );

    socket.on('ack', (ack: Ack) => {
      setScreen((prev) => {
        if (prev.kind !== 'ready') return prev;
        // Older servers sent no id; fall back to the name so the list still updates.
        const id = ack.contactId ?? ack.contactName;
        const exists = prev.data.acks.some((a) => a.contactId === id);
        const nextAcks = exists
          ? prev.data.acks.map((a) => (a.contactId === id ? { ...a, ...ack, contactId: id } : a))
          : [{ ...ack, contactId: id }, ...prev.data.acks];
        return {
          kind: 'ready',
          data: { ...prev.data, acks: nextAcks },
        };
      });
    });

    return () => {
      socket.disconnect();
      socketRef.current = null;
      setSocketConnected(false);
    };
  }, [screen.kind, token, submittedPin, fetchShareView]);

  // 10s polling fallback until the socket has joined the trip
  useEffect(() => {
    if (screen.kind !== 'ready' || socketConnected) return;
    const id = setInterval(() => {
      void fetchShareView(submittedPin);
    }, 10_000);
    return () => clearInterval(id);
  }, [screen.kind, socketConnected, fetchShareView, submittedPin]);

  async function runUserLoad(pinValue: string) {
    setRequestPending(true);
    try {
      await fetchShareView(pinValue);
    } finally {
      setRequestPending(false);
    }
  }

  async function handlePinSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (requestPending) return;
    const value = pin.trim();
    // The effect on submittedPin loads the trip after this; it also keeps sockets and
    // polling on the right PIN. Re-sending the same PIN needs an explicit load.
    setSubmittedPin(value);
    await runUserLoad(value);
  }

  async function sendResponse(kind: AckKind) {
    if (ackSending) return;
    setAckSending(true);
    setAckError(null);
    try {
      const headers: Record<string, string> = {};
      if (submittedPin) headers['x-share-pin'] = submittedPin;
      const path = kind === 'on_my_way' ? 'ack' : 'respond';
      if (kind !== 'on_my_way') headers['content-type'] = 'application/json';
      const res = await fetch(`${API_BASE}/share/${encodeURIComponent(token)}/${path}`, {
        method: 'POST',
        headers,
        body: kind === 'on_my_way' ? undefined : JSON.stringify({ action: kind }),
      });
      if (res.ok) {
        await fetchShareView(submittedPin);
        return;
      }
      const body = (await res.json().catch(() => null)) as
        | { error?: { message?: string } }
        | null;
      setAckError(
        body?.error?.message ?? 'Could not send your update. Please try again.',
      );
    } catch {
      setAckError('Could not reach Cove. Check your internet connection and try again.');
    } finally {
      setAckSending(false);
    }
  }

  // My own response: matched by link recipient id; by name only for an older server.
  const myAck =
    screen.kind === 'ready'
      ? screen.data.acks.find((a) =>
          screen.data.viewerId ? a.contactId === screen.data.viewerId : a.contactName === screen.data.contactName,
        )
      : undefined;

  return (
    <div className="sc-page">
      <header className="sc-appbar">
        <div className="sc-brand">
          <img src={`${import.meta.env.BASE_URL}safecircle.svg`} alt="" width={32} height={32} />
          <span>Cove</span>
        </div>
        {screen.kind === 'ready' && (
          <span
            className={`sc-status-pill ${
              screen.data.trip.status === 'sos'
                ? 'sc-status-pill--sos'
                : screen.data.trip.status === 'arrived'
                  ? 'sc-status-pill--safe'
                  : ''
            }`}
            aria-live="polite"
          >
            {screen.data.trip.statusLabel}
          </span>
        )}
      </header>

      <main className="sc-main">
        {screen.kind === 'loading' && (
          <div aria-busy="true" aria-live="polite">
            <section className="sc-card">
              <p className="sc-loading-line">
                <span className="sc-spinner" aria-hidden="true" />
                Loading trip details...
              </p>
              <div className="sc-skeleton" style={{ width: '60%', height: 22, marginTop: 12 }} />
              <div className="sc-skeleton" style={{ width: '85%', height: 16, marginTop: 10 }} />
            </section>
            <div className="sc-skeleton sc-map-wrap" style={{ marginTop: 16 }} />
          </div>
        )}

        {screen.kind === 'pin' && (
          <section className="sc-card">
            <div style={{ display: 'flex', alignItems: 'center', gap: 10, marginBottom: 12 }}>
              <Lock size={24} aria-hidden="true" />
              <h1>Enter trip PIN</h1>
            </div>
            <p className="sc-muted" role="alert">
              {screen.message}
            </p>
            <form onSubmit={handlePinSubmit} style={{ display: 'grid', gap: 14, marginTop: 12 }}>
              <div>
                <label className="sc-label" htmlFor="share-pin-input">
                  4 to 6 digit PIN
                </label>
                <input
                  id="share-pin-input"
                  className="sc-input"
                  type="password"
                  inputMode="numeric"
                  autoComplete="one-time-code"
                  value={pin}
                  onChange={(e) => setPin(e.target.value)}
                  disabled={screen.locked}
                  required
                />
              </div>
              <button
                type="submit"
                className="sc-btn"
                disabled={screen.locked || !pin.trim() || requestPending}
                aria-busy={requestPending}
              >
                {requestPending && <span className="sc-spinner" aria-hidden="true" />}
                {requestPending ? 'Checking PIN...' : 'Unlock trip view'}
              </button>
            </form>
          </section>
        )}

        {(screen.kind === 'expired' || screen.kind === 'revoked') && (
          <section className="sc-card sc-card--safe">
            <div style={{ display: 'flex', alignItems: 'center', gap: 10, marginBottom: 8 }}>
              <CheckCircle2 size={26} aria-hidden="true" />
              <h1>{screen.kind === 'revoked' ? 'Link revoked' : 'Trip ended'}</h1>
            </div>
            <p style={{ fontSize: 18, margin: 0 }}>{screen.message}</p>
          </section>
        )}

        {screen.kind === 'error' && (
          <section className="sc-card" role="alert">
            <h1>Could not load trip</h1>
            <p>{screen.message}</p>
            <button
              type="button"
              className="sc-btn"
              onClick={() => void runUserLoad(submittedPin)}
              disabled={requestPending}
              aria-busy={requestPending}
            >
              {requestPending ? (
                <span className="sc-spinner" aria-hidden="true" />
              ) : (
                <RefreshCw size={20} aria-hidden="true" />
              )}
              {requestPending ? 'Trying again...' : 'Try again'}
            </button>
          </section>
        )}

        {screen.kind === 'ready' && (
          <>
            {failedRefreshes > 0 && !socketConnected && (
              <p className="sc-muted" role="status">
                Having trouble connecting. Showing the last update and trying again.
              </p>
            )}
            {screen.data.trip.status === 'sos' && (
              <div className="sc-banner-sos" role="alert" aria-live="assertive">
                <AlertTriangle size={28} aria-hidden="true" />
                <div>
                  <div>SOS active: {screen.data.trip.userName} needs help right now.</div>
                  <div style={{ fontSize: 16, fontWeight: 400, marginTop: 4 }}>
                    {screen.data.trip.silent
                      ? 'This is a silent SOS. Do not call or text them: it could put them at risk. Call 112 and share their location.'
                      : 'Please call them immediately or coordinate with other responders.'}
                  </div>
                </div>
              </div>
            )}

            {screen.data.trip.status === 'alert' && (
              <div className="sc-banner-alert" role="alert" aria-live="assertive">
                <AlertTriangle size={26} aria-hidden="true" />
                <div>
                  <div>{screen.data.trip.userName} did not answer a check-in. This is not an SOS.</div>
                  <div style={{ fontSize: 16, fontWeight: 400, marginTop: 4 }}>
                    Please call or message them to confirm they are safe.
                  </div>
                </div>
              </div>
            )}

            <section className="sc-card">
              <h1 style={{ fontSize: 22, marginBottom: 6 }}>
                Following {screen.data.trip.userName}
              </h1>
              <p style={{ margin: '4px 0', display: 'flex', alignItems: 'center', gap: 8 }}>
                <MapPin size={18} aria-hidden="true" />
                {!screen.data.trip.emergency && <span>{screen.data.trip.destination ? `Destination: ${screen.data.trip.destination.label}` : 'No destination set'}</span>}
              </p>
              {screen.data.trip.travelMode && (
                <p style={{ margin: '4px 0', display: 'flex', alignItems: 'center', gap: 8 }}>
                  <Navigation size={18} aria-hidden="true" />
                  <span>{TRAVEL_TEXT[screen.data.trip.travelMode]}</span>
                </p>
              )}
              <p className="sc-muted" style={{ margin: '4px 0', display: 'flex', alignItems: 'center', gap: 8 }}>
                <Clock size={18} aria-hidden="true" />
                <span>
                  Status: {screen.data.trip.statusLabel}
                  {screen.data.lastLocation
                    ? ` | Last update ${formatRelativeTime(screen.data.lastLocation.ts)}`
                    : ' | Waiting for first location update'}
                </span>
              </p>
              <p className="sc-muted" style={{ margin: '4px 0', fontSize: 14 }}>
                Last opened: {formatRelativeTime(screen.data.lastOpenedAt)}
              </p>
            </section>

            <section aria-label="Live trip map">
              <div className="sc-map-wrap">
                {(() => {
                  const destination = screen.data.trip.emergency ? null : screen.data.trip.destination;
                  const center = screen.data.lastLocation ?? destination;
                  if (!center) return <p>Waiting for GPS location.</p>;
                  const centerLat = center.lat;
                  const centerLng = center.lng;
                  const polylinePositions = routeSegments(screen.data.route);
                  return (
                    <MapContainer
                      center={[centerLat, centerLng]}
                      zoom={15}
                      zoomControl={false}
                      ref={setMap}
                      style={{ width: '100%', height: '100%' }}
                    >
                      <TileLayer
                        attribution='&copy; <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap</a> contributors'
                        key={tileAttempt}
                        maxNativeZoom={19}
                        eventHandlers={{ tileerror: () => setTileError(true) }}
                        url="https://tile.openstreetmap.org/{z}/{x}/{y}.png"
                      />
                      <FollowMap lat={centerLat} lng={centerLng} following={following} />
                      <StopFollowOnDrag onDrag={stopFollowing} />
                      {polylinePositions.length > 0 && (
                        <Polyline
                          positions={polylinePositions}
                          pathOptions={{ color: '#25344F', weight: 4 }}
                        />
                      )}
                      {destination && <CircleMarker
                        center={[destination.lat, destination.lng]}
                        radius={10}
                        pathOptions={{
                          color: '#25344F',
                          fillColor: '#25344F',
                          fillOpacity: 0.9,
                          weight: 3,
                        }}
                      >
                        <Tooltip permanent direction="top">
                          Destination: {destination.label}
                        </Tooltip>
                      </CircleMarker>}
                      {screen.data.lastLocation && (
                        <>
                          {/* They are somewhere inside this circle: the radius is in metres. */}
                          {screen.data.lastLocation.accuracy != null && <Circle
                            center={[
                              screen.data.lastLocation.lat,
                              screen.data.lastLocation.lng,
                            ]}
                            radius={screen.data.lastLocation.accuracy}
                            pathOptions={{
                              color: '#25344F',
                              fillColor: '#D5B893',
                              fillOpacity: 0.25,
                              weight: 2,
                            }}
                          />}
                          <CircleMarker
                            center={[
                              screen.data.lastLocation.lat,
                              screen.data.lastLocation.lng,
                            ]}
                            radius={7}
                            pathOptions={{
                              color: '#25344F',
                              fillColor:
                                screen.data.trip.status === 'sos' ? '#632024' : '#D5B893',
                              fillOpacity: 1,
                              weight: 2,
                            }}
                          >
                            <Tooltip direction="top">
                              {screen.data.trip.userName}
                            </Tooltip>
                          </CircleMarker>
                        </>
                      )}
                    </MapContainer>
                  );
                })()}
                <div className="sc-map-controls">
                  {tileError && <button type="button" className="sc-map-btn" onClick={() => {
                    setTileError(false);
                    setTileAttempt(n => n + 1);
                  }}>Retry map</button>}
                  <button
                    type="button"
                    className="sc-map-btn"
                    onClick={() => map?.zoomIn()}
                    disabled={!map}
                  >
                    <Plus size={18} aria-hidden="true" />
                    Zoom in
                  </button>
                  <button
                    type="button"
                    className="sc-map-btn"
                    onClick={() => map?.zoomOut()}
                    disabled={!map}
                  >
                    <Minus size={18} aria-hidden="true" />
                    Zoom out
                  </button>
                  <button
                    type="button"
                    className={`sc-map-btn ${following ? '' : 'sc-map-btn--highlight'}`}
                    onClick={() => {
                      const loc = screen.data.lastLocation ?? screen.data.trip.destination;
                      setFollowing(true);
                      if (loc) map?.setView([loc.lat, loc.lng], map.getZoom());
                    }}
                    disabled={!map}
                    aria-pressed={following}
                  >
                    <LocateFixed size={18} aria-hidden="true" />
                    {following ? 'Following' : 'Recenter'}
                  </button>
                </div>
              </div>
              <p className="sc-muted" style={{ fontSize: 14, marginTop: 8 }}>
                {screen.data.lastLocation
                  ? `Map text summary: ${screen.data.trip.userName} is at coordinates ${screen.data.lastLocation.lat.toFixed(4)}, ${screen.data.lastLocation.lng.toFixed(4)}${screen.data.trip.emergency || !screen.data.trip.destination ? "" : `, heading to ${screen.data.trip.destination.label}`}.`
                  : screen.data.trip.emergency || !screen.data.trip.destination ? 'Waiting for GPS location.' : `Map text summary: Destination is ${screen.data.trip.destination.label}. Waiting for GPS location.`}
              </p>
            </section>

            {/* Watchers (parents) and responders can both say what they are doing. */}
            <section className="sc-card" aria-live="polite">
              {myAck && (
                <p className="sc-done">
                  <CheckCircle2 size={22} aria-hidden="true" />
                  {myAckText(myAck.kind, screen.data.trip.userName)}
                </p>
              )}
              {myAck?.kind !== 'reached' && (
                <div style={{ display: 'grid', gap: 8, marginTop: myAck ? 12 : 0 }}>
                  {!myAck && (
                    <button
                      type="button"
                      className="sc-btn sc-btn--safe"
                      style={{ width: '100%' }}
                      onClick={() => void sendResponse('on_my_way')}
                      disabled={ackSending}
                      aria-busy={ackSending}
                    >
                      {ackSending ? (
                        <span className="sc-spinner" aria-hidden="true" />
                      ) : (
                        <Navigation size={20} aria-hidden="true" />
                      )}
                      {ackSending ? 'Sending...' : 'I am on my way'}
                    </button>
                  )}
                  {myAck?.kind !== 'checking' && (
                    <button
                      type="button"
                      className="sc-btn sc-btn--secondary"
                      style={{ width: '100%' }}
                      onClick={() => void sendResponse('checking')}
                      disabled={ackSending}
                    >
                      I am checking on them
                    </button>
                  )}
                  <button
                    type="button"
                    className="sc-btn sc-btn--secondary"
                    style={{ width: '100%' }}
                    onClick={() => void sendResponse('reached')}
                    disabled={ackSending}
                  >
                    I reached them
                  </button>
                </div>
              )}
              {ackError && (
                <p className="sc-error" role="alert">
                  {ackError}
                </p>
              )}
            </section>

            {screen.data.acks.length > 0 && (
              <section className="sc-card sc-card--safe" aria-live="polite">
                <h2 style={{ fontSize: 18, marginBottom: 8, color: 'var(--navy)' }}>
                  Responder updates
                </h2>
                <ul style={{ margin: 0, paddingLeft: 20 }}>
                  {screen.data.acks.map((ack) => (
                    <li key={ack.contactId}>
                      {ackText(ack, screen.data.trip.userName)} ({formatRelativeTime(ack.at)})
                    </li>
                  ))}
                </ul>
              </section>
            )}
          </>
        )}
      </main>
    </div>
  );
}
