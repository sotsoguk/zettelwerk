import crypto from 'node:crypto';
import jwt from 'jsonwebtoken';
import type { FastifyReply, FastifyRequest } from 'fastify';
import type { ZettelDatabase } from './db.js';
import type { ServerConfig } from './config.js';

const SCRYPT_KEYLEN = 64;
const SCRYPT_COST = 16384;
const ACCESS_TOKEN_TTL_SECONDS = 15 * 60; // 15 minutes
const REFRESH_TOKEN_TTL_MS = 30 * 24 * 60 * 60 * 1000; // 30 days

export interface AuthUser {
  id: string;
  username: string;
  displayName: string;
  role: 'admin' | 'user';
}

interface AccessTokenPayload {
  sub: string;
  tv: number;
  type: 'access';
}

export function hashPassword(password: string): Promise<string> {
  return new Promise((resolve, reject) => {
    const salt = crypto.randomBytes(16).toString('hex');
    crypto.scrypt(password, salt, SCRYPT_KEYLEN, { N: SCRYPT_COST }, (err, derivedKey) => {
      if (err) return reject(err);
      resolve(`scrypt:${salt}:${derivedKey.toString('hex')}`);
    });
  });
}

export function verifyPassword(password: string, storedHash: string): Promise<boolean> {
  return new Promise((resolve, reject) => {
    const parts = storedHash.split(':');
    if (parts.length !== 3 || parts[0] !== 'scrypt') {
      return resolve(false);
    }
    const [, salt, keyHex] = parts;
    const expected = Buffer.from(keyHex, 'hex');
    crypto.scrypt(password, salt, SCRYPT_KEYLEN, { N: SCRYPT_COST }, (err, derivedKey) => {
      if (err) return reject(err);
      if (derivedKey.length !== expected.length) return resolve(false);
      resolve(crypto.timingSafeEqual(derivedKey, expected));
    });
  });
}

export function sha256Hex(value: string): string {
  return crypto.createHash('sha256').update(value).digest('hex');
}

export function signAccessToken(userId: string, tokenVersion: number, secret: string): string {
  const payload: AccessTokenPayload = {
    sub: userId,
    tv: tokenVersion,
    type: 'access',
  };
  return jwt.sign(payload, secret, {
    algorithm: 'HS256',
    expiresIn: ACCESS_TOKEN_TTL_SECONDS,
  });
}

export function verifyAccessToken(
  token: string,
  db: ZettelDatabase,
  secret: string
): AuthUser | null {
  try {
    // Hardcode expected algorithm ('HS256') to reject 'none' or asymmetric confusion
    const decoded = jwt.verify(token, secret, { algorithms: ['HS256'] }) as AccessTokenPayload;
    if (!decoded || decoded.type !== 'access' || typeof decoded.sub !== 'string') {
      return null;
    }

    const row = db
      .prepare(
        `SELECT id, username, display_name, role, token_version FROM users WHERE id = ?`
      )
      .get(decoded.sub) as
      | {
          id: string;
          username: string;
          display_name: string;
          role: 'admin' | 'user';
          token_version: number;
        }
      | undefined;

    if (!row || row.token_version !== decoded.tv) {
      return null;
    }

    return {
      id: row.id,
      username: row.username,
      displayName: row.display_name,
      role: row.role,
    };
  } catch {
    return null;
  }
}

export function issueSessionTokens(
  db: ZettelDatabase,
  config: ServerConfig,
  userId: string,
  tokenVersion: number,
  deviceName: string
): { accessToken: string; refreshToken: string; expiresIn: number } {
  const accessToken = signAccessToken(userId, tokenVersion, config.jwtSecret);
  const refreshToken = crypto.randomBytes(32).toString('base64url');
  const now = Date.now();

  db.prepare(
    `INSERT INTO refresh_tokens (id, user_id, token_hash, device_name, expires_at, revoked, created_at)
     VALUES (?, ?, ?, ?, ?, 0, ?)`
  ).run(
    crypto.randomUUID(),
    userId,
    sha256Hex(refreshToken),
    deviceName.slice(0, 64),
    now + REFRESH_TOKEN_TTL_MS,
    now
  );

  return {
    accessToken,
    refreshToken,
    expiresIn: ACCESS_TOKEN_TTL_SECONDS,
  };
}

export function createAuthPreHandler(db: ZettelDatabase, config: ServerConfig) {
  return async function requireAuth(request: FastifyRequest, reply: FastifyReply) {
    const authHeader = request.headers.authorization;
    if (!authHeader || !authHeader.startsWith('Bearer ')) {
      return reply.code(401).send({ error: 'Authentication required' });
    }
    const token = authHeader.slice('Bearer '.length).trim();
    const user = verifyAccessToken(token, db, config.jwtSecret);
    if (!user) {
      return reply.code(401).send({ error: 'Invalid or expired token' });
    }
    (request as FastifyRequest & { authUser: AuthUser }).authUser = user;
  };
}

export function getAuthUser(request: FastifyRequest): AuthUser {
  const user = (request as FastifyRequest & { authUser?: AuthUser }).authUser;
  if (!user) {
    throw new Error('Auth user not attached to request');
  }
  return user;
}
