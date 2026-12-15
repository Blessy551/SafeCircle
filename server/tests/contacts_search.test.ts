import request from 'supertest';
import { describe, expect, it } from 'vitest';
import { createApp } from '../src/app.js';
import { UserModel } from '../src/modules/auth/auth.model.js';
import { registerUser, setupTestDb } from './setup.js';

setupTestDb();

const app = createApp();

async function user(name: string, email: string): Promise<string> {
  const res = await registerUser(app, { name, email, phone: '+919876543210', password: 'password123' });
  expect(res.status).toBe(200);
  return res.body.accessToken as string;
}

async function search(token: string, name: string) {
  const res = await request(app).get('/contacts/search').query({ name }).set('Authorization', `Bearer ${token}`);
  return res;
}

const names = (res: request.Response) => (res.body.accounts as { name: string }[]).map((a) => a.name);

describe('Contact name search', () => {
  it('finds people by any whole word of their name, in any order and case', async () => {
    const me = await user('Asha Rao', 'asha@example.com');
    await user('Ravi Kumar', 'ravi@example.com');

    for (const q of ['Ravi Kumar', 'ravi kumar', 'Ravi', 'kumar', 'Kumar Ravi', '  ravi   kumar  ']) {
      const res = await search(me, q);
      expect(res.status).toBe(200);
      expect(names(res), q).toEqual(['Ravi Kumar']);
      expect(res.body.accounts[0].maskedEmail).toBe('r***@example.com');
      expect(res.body.matchesYou).toBe(false);
    }
  });

  it('does not match parts of words, so three letters cannot sweep the directory', async () => {
    const me = await user('Asha Rao', 'asha@example.com');
    await user('Ravi Kumar', 'ravi@example.com');

    for (const q of ['Rav', 'Kum', 'avi', 'Ravi Kumarr', 'Ravi Singh']) {
      const res = await search(me, q);
      expect(res.status).toBe(200);
      expect(names(res), q).toEqual([]);
    }
  });

  it('treats regex characters as plain text', async () => {
    const me = await user('Asha Rao', 'asha@example.com');
    await user('Ravi Kumar', 'ravi@example.com');

    for (const q of ['...', '.*.*', 'R.vi', '(?=.*)', 'Ravi|Asha']) {
      const res = await search(me, q);
      expect(res.status).toBe(200);
      expect(names(res), q).toEqual([]);
    }
  });

  it('leaves you out of your own results and says the name was yours', async () => {
    const me = await user('Asha Rao', 'asha@example.com');

    const res = await search(me, 'Asha Rao');
    expect(res.status).toBe(200);
    expect(res.body.accounts).toEqual([]);
    expect(res.body.matchesYou).toBe(true);
  });

  it('still hides accounts that have not verified their email', async () => {
    const me = await user('Asha Rao', 'asha@example.com');
    await user('Ravi Kumar', 'ravi@example.com');
    await UserModel.updateOne({ email: 'ravi@example.com' }, { $set: { emailVerified: false } });

    const res = await search(me, 'Ravi');
    expect(names(res)).toEqual([]);
  });

  it('still needs at least 3 letters', async () => {
    const me = await user('Asha Rao', 'asha@example.com');
    const res = await search(me, 'Ra');
    expect(res.status).toBe(400);
  });
});
