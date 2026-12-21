/**
 * Vitest setup file
 * Global test configuration and mocks
 */

import { vi } from 'vitest';
import { config } from '@vue/test-utils';
import i18n from '@/i18n';

config.global.plugins.push(i18n);

// Mock environment variables
vi.stubEnv('VITE_API_BASE_URL', 'http://localhost:8000');
vi.stubEnv('VITE_MAPBOX_TOKEN', 'test-mapbox-token');

// Mock window.fetch for Mapbox API calls
global.fetch = vi.fn();

// Mock console methods to reduce noise in tests
global.console = {
  ...console,
  log: vi.fn(),
  debug: vi.fn(),
  info: vi.fn(),
  warn: vi.fn(),
  error: vi.fn(),
};
