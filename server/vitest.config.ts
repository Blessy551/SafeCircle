import { randomBytes } from 'node:crypto';
import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    env: { LOCATION_KEY: randomBytes(32).toString('hex') },
    environment: 'node',
    globals: true,
    testTimeout: 30000,
    hookTimeout: 30000,
    // Many workers each start an in-memory Mongo; past 4 the timing-based tests get flaky.
    maxWorkers: 4,
    minWorkers: 1,
  },
});
