import { MongoMemoryServer } from 'mongodb-memory-server';
import type { Express } from 'express';
import mongoose from 'mongoose';
import request from 'supertest';
import { afterAll, afterEach, beforeAll } from 'vitest';
import jwt from 'jsonwebtoken';
import { env } from '../src/config/env.js';
import { UserModel } from '../src/modules/auth/auth.model.js';
import { CircleModel } from '../src/modules/circles/circles.model.js';

let mongoServer: MongoMemoryServer;

/** Registers, skips the emailed code and signs in. Answers with the login response. */
export async function registerUser(
  app: Express,
  user: { name: string; email: string; phone: string; password: string },
) {
  await request(app).post('/auth/register').send({ ageConfirmed: true, ...user }).expect(201);
  await UserModel.updateOne({ email: user.email.toLowerCase() }, { $set: { emailVerified: true } });
  return request(app).post('/auth/login').send({ email: user.email, password: user.password });
}

export function setupTestDb(): void {
  beforeAll(async () => {
    mongoServer = await MongoMemoryServer.create();
    await mongoose.connect(mongoServer.getUri());
    // Same as the server: unique indexes must exist before the first test writes.
    await Promise.all(mongoose.modelNames().map((name) => mongoose.model(name).init()));
  });

  afterEach(async () => {
    const collections = mongoose.connection.collections;
    for (const key of Object.keys(collections)) {
      await collections[key].deleteMany({});
    }
  });

  afterAll(async () => {
    await mongoose.disconnect();
    if (mongoServer) {
      await mongoServer.stop();
    }
  });
}

/**
 * Test fixture standing in for a migrated legacy contact: POST /circles/:id/contacts adds an
 * email-only person to a circle the caller owns, or, when the email belongs to an account, adds
 * that account as a member (as if they accepted an invite). The real API cannot do this any more.
 */
export function withEmailOnlyFixture(app: Express): Express {
  app.post('/circles/:id/contacts', async (req, res) => {
    const auth = req.headers.authorization?.slice(7) ?? '';
    const { sub } = jwt.verify(auth, env.JWT_SECRET) as { sub: string };
    const account = await UserModel.findOne({ email: String(req.body.email).toLowerCase() });
    if (account) {
      await CircleModel.updateOne(
        { _id: req.params.id, ownerId: sub },
        { $push: { members: { userId: account._id, joinedAt: new Date(), via: 'invite' } } },
      );
      res.status(201).json({ contact: { _id: String(account._id), name: account.name, email: account.email } });
      return;
    }
    const entry = {
      _id: new mongoose.Types.ObjectId(),
      name: req.body.name,
      email: String(req.body.email).toLowerCase(),
      phone: req.body.phone ?? '',
      relationship: req.body.relationship ?? '',
    };
    const done = await CircleModel.updateOne({ _id: req.params.id, ownerId: sub }, { $push: { emailOnly: entry } });
    if (done.matchedCount === 0) {
      res.status(404).json({ error: { code: 'CIRCLE_NOT_FOUND', message: 'Circle not found.' } });
      return;
    }
    res.status(201).json({ contact: { ...entry, _id: String(entry._id) } });
  });
  return app;
}
