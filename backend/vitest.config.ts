import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    include: ['test/**/*.test.ts'],
    environment: 'node',
    pool: 'forks',
    // The first test of a file starts the server and its in-memory database, which takes 4–5 s on
    // a busy CI runner while the files run in parallel; vitest's 5 s default made that flaky.
    testTimeout: 30_000,
    hookTimeout: 30_000,
  },
});
