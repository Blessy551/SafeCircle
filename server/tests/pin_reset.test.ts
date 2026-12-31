import request from 'supertest';
import { afterEach, beforeEach, expect, it } from 'vitest';
import { createDefaultProviders, setAlertProviders } from '../src/alerts/alertWorker.js';
import type { AlertPayload } from '../src/alerts/provider.js';
import { createApp } from '../src/app.js';
import { TripModel } from '../src/modules/trips/trips.model.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();
const app = createApp();
const password = 'password123';
let token: string;
let userId: string;
let sent: AlertPayload[];

const post = (path: string, body: object) => request(app).post(path).set('Authorization', `Bearer ${token}`).send(body);
const forgot = (pw = password) => post('/me/pin/forgot', { password: pw });
const reset = (code: string, safePin = '9876') => post('/me/pin/reset', { password, code, safePin });
const pinWorks = async (pin: string) => (await post('/auth/verify-pin', { pin })).body.ok;
const code = () => /\b\d{6}\b/.exec(sent.at(-1)!.body)![0];
const trip = (fields: object) =>
  TripModel.create({
    userId, circleIds: [], destination: { lat: 1, lng: 1, label: 'Library' },
    expectedArrival: new Date(), startedAt: new Date(), ...fields,
  });

beforeEach(async () => {
  const res = await registerUser(app, { name: 'Riya', email: 'riya@example.com', phone: '+919876543210', password });
  token = res.body.accessToken;
  userId = res.body.user.id;
  await request(app).put('/me').set('Authorization', `Bearer ${token}`).send({ safePin: '1357', duressPin: '2468' }).expect(200);
  sent = [];
  const email = { send: async (a: AlertPayload) => { sent.push(a); return { id: 'x' }; } };
  setAlertProviders({ email, sms: email });
});
afterEach(() => setAlertProviders(createDefaultProviders()));

it('sets a new safe PIN with the password and the emailed code, once', async () => {
  await forgot().expect(204);
  expect(sent).toHaveLength(1);
  await reset(code()).expect(200);
  expect(await pinWorks('9876')).toBe(true);
  expect(await pinWorks('1357')).toBe(false);
  await reset(code(), '5555').expect(400);
});

it('needs the right password, the right code and a PIN that is not the duress PIN', async () => {
  await forgot('wrong-password').expect(403);
  expect(sent).toHaveLength(0);
  await forgot().expect(204);
  await reset(code() === '000000' ? '000001' : '000000').expect(400);
  expect((await reset(code(), '2468')).body.error.code).toBe('PIN_CONFLICT');
  expect(await pinWorks('1357')).toBe(true);
});

it('is blocked while a trip is open', async () => {
  await forgot().expect(204);
  await trip({ status: 'active' });
  expect((await reset(code())).body.error.code).toBe('TRIP_OPEN');
  expect((await forgot()).body.error.code).toBe('TRIP_OPEN');
  expect(await pinWorks('1357')).toBe(true);
});

it('is blocked during a silent SOS, without giving it away', async () => {
  await forgot().expect(204);
  await trip({ status: 'sos', duress: { at: new Date(), shownStatus: 'arrived' } });
  expect((await reset(code())).body.error.code).toBe('INVALID_RESET_CODE');
  expect((await forgot()).body.error.code).toBe('EMAIL_NOT_SENT');
  expect(await pinWorks('1357')).toBe(true);
});
