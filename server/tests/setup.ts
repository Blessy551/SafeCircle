import { MongoMemoryServer } from 'mongodb-memory-server';
import type { Express } from 'express';
import mongoose from 'mongoose';
import request from 'supertest';
import { afterAll, afterEach, beforeAll } from 'vitest';
import { UserModel } from '../src/modules/auth/auth.model.js';

let mongoServer: MongoMemoryServer;

/** Registers, skips the emailed code and signs in. Answers with the login response. */
export async function registerUser(
  app: Express,
  user: { name: string; email: string; phone: string; password: string },
) {
  await request(app).post('/auth/register').send(user).expect(201);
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
