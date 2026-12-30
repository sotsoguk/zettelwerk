import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';

export interface ServerConfig {
  host: string;
  port: number;
  dataDir: string;
  mediaDir: string;
  dbPath: string;
  jwtSecret: string;
  allowRegistration: boolean;
  corsOrigins: string[];
  maxUploadBytes: number;
}

function resolveJwtSecret(dataDir: string): string {
  const fromEnv = process.env.JWT_SECRET?.trim();
  if (fromEnv && fromEnv.length >= 32) {
    return fromEnv;
  }

  if (process.env.NODE_ENV === 'production') {
    throw new Error('JWT_SECRET environment variable (min 32 chars) is required in production.');
  }

  // Non-production / local sandbox fallback: persist a cryptographically random secret
  const secretPath = path.join(dataDir, '.jwt_secret');
  if (fs.existsSync(secretPath)) {
    const existing = fs.readFileSync(secretPath, 'utf-8').trim();
    if (existing.length >= 32) {
      return existing;
    }
  }

  const generated = crypto.randomBytes(32).toString('hex');
  fs.mkdirSync(dataDir, { recursive: true });
  fs.writeFileSync(secretPath, generated, { mode: 0o600 });
  console.warn(
    '[security] Generated ephemeral JWT secret in data directory. Set JWT_SECRET env var for production.'
  );
  return generated;
}

export function loadConfig(overrides: Partial<ServerConfig> = {}): ServerConfig {
  const dataDir = path.resolve(overrides.dataDir ?? process.env.DATA_DIR ?? './data');
  const mediaDir = path.join(dataDir, 'media');
  const dbPath = path.join(dataDir, 'zettelwerk.db');

  fs.mkdirSync(mediaDir, { recursive: true });

  const corsRaw = process.env.CORS_ORIGINS ?? '';
  const corsOrigins =
    overrides.corsOrigins ??
    corsRaw
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean);

  return {
    host: overrides.host ?? process.env.HOST ?? '127.0.0.1',
    port: overrides.port ?? Number(process.env.PORT ?? 8787),
    dataDir,
    mediaDir,
    dbPath,
    jwtSecret: overrides.jwtSecret ?? resolveJwtSecret(dataDir),
    allowRegistration:
      overrides.allowRegistration ?? (process.env.ALLOW_REGISTRATION ?? 'true').toLowerCase() === 'true',
    corsOrigins,
    maxUploadBytes: overrides.maxUploadBytes ?? 10 * 1024 * 1024, // 10 MB
  };
}
