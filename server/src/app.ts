import crypto from 'node:crypto';
import fs from 'node:fs/promises';
import path from 'node:path';
import Fastify, { type FastifyInstance } from 'fastify';
import cors from '@fastify/cors';
import helmet from '@fastify/helmet';
import multipart from '@fastify/multipart';
import rateLimit from '@fastify/rate-limit';
import websocket from '@fastify/websocket';
import sharp from 'sharp';
import { z } from 'zod';
import {
  createAuthPreHandler,
  getAuthUser,
  hashPassword,
  issueSessionTokens,
  sha256Hex,
  verifyAccessToken,
  verifyPassword,
} from './auth.js';
import type { ServerConfig } from './config.js';
import { currentSyncSeq, nextSyncSeq, openDatabase, type ZettelDatabase } from './db.js';
import {
  canReadMedia,
  canWriteFolder,
  canWriteNote,
  getFolderPermission,
  getNotePermission,
  getUsersWithFolderAccess,
  getUsersWithNoteAccess,
} from './permissions.js';
import { SyncHub } from './ws.js';

// TODO(security): Consider adding optional OAuth2/OIDC (e.g. Authelia/Authentik) and MFA (TOTP)
// if this server is exposed directly to the public internet rather than behind Tailscale/WireGuard.
// TODO(security): Consider integrating leaked-password checks (HIBP k-anonymity) on registration.
// TODO(security): Consider optional ClamAV/malware scanning for uploaded media if untrusted users are added.

const USERNAME_REGEX = /^[a-z0-9._-]{3,32}$/;
const UUID_REGEX = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const registerSchema = z.object({
  username: z.string().trim().toLowerCase().regex(USERNAME_REGEX, 'Invalid username format'),
  displayName: z.string().trim().min(1).max(64),
  password: z.string().min(8, 'Password must be at least 8 characters').max(128),
  deviceName: z.string().trim().max(64).optional().default('unknown'),
});

const loginSchema = z.object({
  username: z.string().trim().toLowerCase().regex(USERNAME_REGEX),
  password: z.string().min(1).max(128),
  deviceName: z.string().trim().max(64).optional().default('unknown'),
});

const refreshSchema = z.object({
  refreshToken: z.string().min(20).max(256),
  deviceName: z.string().trim().max(64).optional().default('unknown'),
});

const logoutSchema = z.object({
  refreshToken: z.string().min(20).max(256).optional(),
  all: z.boolean().optional().default(false),
});

const folderPushSchema = z.object({
  id: z.string().regex(UUID_REGEX),
  parentId: z.string().regex(UUID_REGEX).nullable().optional(),
  name: z.string().trim().min(1).max(120),
  icon: z.string().trim().min(1).max(40).optional().default('folder'),
  color: z.string().trim().max(20).nullable().optional(),
  sortOrder: z.number().int().min(0).max(100000).optional().default(0),
  updatedAt: z.number().int().positive(),
  deletedAt: z.number().int().positive().nullable().optional(),
});

const notePushSchema = z.object({
  id: z.string().regex(UUID_REGEX),
  folderId: z.string().regex(UUID_REGEX).nullable().optional(),
  title: z.string().max(300),
  contentJson: z.string().max(2 * 1024 * 1024), // 2 MB max note JSON
  plainText: z.string().max(1 * 1024 * 1024).optional().default(''),
  tags: z.array(z.string().trim().min(1).max(40)).max(50).optional().default([]),
  isPinned: z.boolean().optional().default(false),
  createdAt: z.number().int().positive(),
  updatedAt: z.number().int().positive(),
  deletedAt: z.number().int().positive().nullable().optional(),
});

const syncPushSchema = z.object({
  folders: z.array(folderPushSchema).max(200).optional().default([]),
  notes: z.array(notePushSchema).max(200).optional().default([]),
});

const shareFolderSchema = z.object({
  folderId: z.string().regex(UUID_REGEX),
  targetUserId: z.string().regex(UUID_REGEX),
  permission: z.enum(['read', 'write']),
});

const unshareFolderSchema = z.object({
  folderId: z.string().regex(UUID_REGEX),
  targetUserId: z.string().regex(UUID_REGEX),
});

const shareNoteSchema = z.object({
  noteId: z.string().regex(UUID_REGEX),
  targetUserId: z.string().regex(UUID_REGEX),
  permission: z.enum(['read', 'write']),
});

const unshareNoteSchema = z.object({
  noteId: z.string().regex(UUID_REGEX),
  targetUserId: z.string().regex(UUID_REGEX),
});

export interface BuiltServer {
  app: FastifyInstance;
  db: ZettelDatabase;
  hub: SyncHub;
  close: () => Promise<void>;
}

function resolveMediaPath(mediaDir: string, storageName: string): string {
  const safeBase = path.basename(storageName);
  const resolvedMediaDir = path.resolve(mediaDir);
  const resolved = path.resolve(resolvedMediaDir, safeBase);
  if (!resolved.startsWith(resolvedMediaDir + path.sep)) {
    throw new Error('Invalid media path');
  }
  return resolved;
}

export async function buildServer(config: ServerConfig): Promise<BuiltServer> {
  const db = openDatabase(config.dbPath);
  const hub = new SyncHub();

  const app = Fastify({
    logger: {
      level: process.env.NODE_ENV === 'test' ? 'silent' : 'info',
      redact: ['req.headers.authorization', 'req.body.password', 'req.body.refreshToken'],
    },
    bodyLimit: 4 * 1024 * 1024,
  });

  await app.register(helmet, {
    contentSecurityPolicy: {
      directives: {
        defaultSrc: ["'none'"],
        frameAncestors: ["'none'"],
      },
    },
    frameguard: { action: 'deny' },
    noSniff: true,
  });

  await app.register(cors, {
    origin: config.corsOrigins.length > 0 ? config.corsOrigins : false,
    methods: ['GET', 'POST'],
    allowedHeaders: ['Authorization', 'Content-Type'],
  });

  await app.register(rateLimit, {
    max: 300,
    timeWindow: '1 minute',
  });

  await app.register(multipart, {
    limits: {
      fileSize: config.maxUploadBytes,
      files: 1,
    },
  });

  await app.register(websocket);

  const requireAuth = createAuthPreHandler(db, config);

  // Healthcheck
  app.get('/health', async () => ({
    status: 'ok',
    service: 'zettelwerk-server',
  }));

  // --- AUTH ---

  app.post(
    '/api/auth/register',
    { config: { rateLimit: { max: 15, timeWindow: '1 minute' } } },
    async (request, reply) => {
      const parsed = registerSchema.safeParse(request.body);
      if (!parsed.success) {
        return reply.code(400).send({ error: 'Invalid registration input' });
      }
      const { username, displayName, password, deviceName } = parsed.data;

      const userCountRow = db.prepare(`SELECT COUNT(*) AS cnt FROM users`).get() as { cnt: number };
      const isFirstUser = userCountRow.cnt === 0;

      if (!isFirstUser && !config.allowRegistration) {
        // Allow admins to create accounts even when public registration is closed
        const authHeader = request.headers.authorization;
        const token = authHeader?.startsWith('Bearer ')
          ? authHeader.slice('Bearer '.length).trim()
          : '';
        const caller = token ? verifyAccessToken(token, db, config.jwtSecret) : null;
        if (!caller || caller.role !== 'admin') {
          return reply.code(403).send({ error: 'Registration is disabled' });
        }
      }

      const existing = db
        .prepare(`SELECT id FROM users WHERE username = ?`)
        .get(username) as { id: string } | undefined;
      if (existing) {
        return reply.code(409).send({ error: 'Username already taken' });
      }

      const passwordHash = await hashPassword(password);
      const userId = crypto.randomUUID();
      const role = isFirstUser ? 'admin' : 'user';
      const now = Date.now();

      db.prepare(
        `INSERT INTO users (id, username, display_name, password_hash, role, token_version, created_at)
         VALUES (?, ?, ?, ?, ?, 1, ?)`
      ).run(userId, username, displayName, passwordHash, role, now);

      // Create a default personal folder for the new user
      const seq = nextSyncSeq(db);
      db.prepare(
        `INSERT INTO folders (id, owner_id, parent_id, name, icon, color, sort_order, updated_at, deleted_at, version)
         VALUES (?, ?, NULL, 'Notizen', 'folder', NULL, 0, ?, NULL, ?)`
      ).run(crypto.randomUUID(), userId, now, seq);

      const tokens = issueSessionTokens(db, config, userId, 1, deviceName);
      return reply.code(201).send({
        user: { id: userId, username, displayName, role },
        ...tokens,
      });
    }
  );

  app.post(
    '/api/auth/login',
    { config: { rateLimit: { max: 20, timeWindow: '1 minute' } } },
    async (request, reply) => {
      const parsed = loginSchema.safeParse(request.body);
      if (!parsed.success) {
        return reply.code(400).send({ error: 'Invalid credentials' });
      }
      const { username, password, deviceName } = parsed.data;

      const user = db
        .prepare(
          `SELECT id, username, display_name, password_hash, role, token_version
           FROM users WHERE username = ?`
        )
        .get(username) as
        | {
            id: string;
            username: string;
            display_name: string;
            password_hash: string;
            role: 'admin' | 'user';
            token_version: number;
          }
        | undefined;

      if (!user) {
        return reply.code(401).send({ error: 'Invalid username or password' });
      }

      const valid = await verifyPassword(password, user.password_hash);
      if (!valid) {
        return reply.code(401).send({ error: 'Invalid username or password' });
      }

      const tokens = issueSessionTokens(db, config, user.id, user.token_version, deviceName);
      return reply.send({
        user: {
          id: user.id,
          username: user.username,
          displayName: user.display_name,
          role: user.role,
        },
        ...tokens,
      });
    }
  );

  app.post(
    '/api/auth/refresh',
    { config: { rateLimit: { max: 30, timeWindow: '1 minute' } } },
    async (request, reply) => {
      const parsed = refreshSchema.safeParse(request.body);
      if (!parsed.success) {
        return reply.code(400).send({ error: 'Invalid refresh request' });
      }
      const { refreshToken, deviceName } = parsed.data;
      const hash = sha256Hex(refreshToken);

      const session = db
        .prepare(
          `SELECT rt.id, rt.user_id, rt.expires_at, rt.revoked,
                  u.username, u.display_name, u.role, u.token_version
           FROM refresh_tokens rt
           JOIN users u ON u.id = rt.user_id
           WHERE rt.token_hash = ?`
        )
        .get(hash) as
        | {
            id: string;
            user_id: string;
            expires_at: number;
            revoked: number;
            username: string;
            display_name: string;
            role: 'admin' | 'user';
            token_version: number;
          }
        | undefined;

      if (!session || session.revoked !== 0 || session.expires_at <= Date.now()) {
        return reply.code(401).send({ error: 'Session expired or revoked' });
      }

      // Rotate refresh token
      db.prepare(`UPDATE refresh_tokens SET revoked = 1 WHERE id = ?`).run(session.id);
      const tokens = issueSessionTokens(
        db,
        config,
        session.user_id,
        session.token_version,
        deviceName
      );

      return reply.send({
        user: {
          id: session.user_id,
          username: session.username,
          displayName: session.display_name,
          role: session.role,
        },
        ...tokens,
      });
    }
  );

  app.post('/api/auth/logout', { preHandler: requireAuth }, async (request, reply) => {
    const authUser = getAuthUser(request);
    const parsed = logoutSchema.safeParse(request.body ?? {});
    if (!parsed.success) {
      return reply.code(400).send({ error: 'Invalid logout request' });
    }

    if (parsed.data.all) {
      db.prepare(`UPDATE users SET token_version = token_version + 1 WHERE id = ?`).run(
        authUser.id
      );
      db.prepare(`UPDATE refresh_tokens SET revoked = 1 WHERE user_id = ?`).run(authUser.id);
    } else if (parsed.data.refreshToken) {
      const hash = sha256Hex(parsed.data.refreshToken);
      db.prepare(`UPDATE refresh_tokens SET revoked = 1 WHERE token_hash = ? AND user_id = ?`).run(
        hash,
        authUser.id
      );
    } else {
      // Fallback: invalidate all sessions for safety
      db.prepare(`UPDATE users SET token_version = token_version + 1 WHERE id = ?`).run(
        authUser.id
      );
      db.prepare(`UPDATE refresh_tokens SET revoked = 1 WHERE user_id = ?`).run(authUser.id);
    }

    return reply.send({ ok: true });
  });

  app.get('/api/auth/me', { preHandler: requireAuth }, async (request) => {
    return { user: getAuthUser(request) };
  });

  app.get('/api/users', { preHandler: requireAuth }, async () => {
    const rows = db
      .prepare(`SELECT id, username, display_name FROM users ORDER BY display_name ASC`)
      .all() as Array<{ id: string; username: string; display_name: string }>;
    return {
      users: rows.map((r) => ({
        id: r.id,
        username: r.username,
        displayName: r.display_name,
      })),
    };
  });

  // --- SYNC ---

  app.get('/api/sync', { preHandler: requireAuth }, async (request, reply) => {
    const authUser = getAuthUser(request);
    const query = request.query as { since?: string };
    const since = query.since ? Number.parseInt(query.since, 10) : 0;
    if (Number.isNaN(since) || since < 0) {
      return reply.code(400).send({ error: 'Invalid since parameter' });
    }

    const serverSeq = currentSyncSeq(db);

    // Folders owned by user OR shared with user, where folder or its share changed since `since`
    const folders = db
      .prepare(
        `SELECT DISTINCT f.id, f.owner_id, f.parent_id, f.name, f.icon, f.color,
                f.sort_order, f.updated_at, f.deleted_at, f.version,
                CASE WHEN f.owner_id = @uid THEN 'owner' ELSE fs.permission END AS permission
         FROM folders f
         LEFT JOIN folder_shares fs ON fs.folder_id = f.id AND fs.user_id = @uid
         WHERE (f.owner_id = @uid OR fs.user_id = @uid)
           AND (f.version > @since OR (fs.version IS NOT NULL AND fs.version > @since))
         ORDER BY f.version ASC`
      )
      .all({ uid: authUser.id, since }) as Array<{
      id: string;
      owner_id: string;
      parent_id: string | null;
      name: string;
      icon: string;
      color: string | null;
      sort_order: number;
      updated_at: number;
      deleted_at: number | null;
      version: number;
      permission: 'owner' | 'read' | 'write';
    }>;

    // Notes owned by user OR directly shared OR inside a shared folder
    const notes = db
      .prepare(
        `SELECT DISTINCT n.id, n.owner_id, n.folder_id, n.title, n.content_json,
                n.plain_text, n.tags_json, n.is_pinned, n.created_at, n.updated_at,
                n.deleted_at, n.version,
                CASE
                  WHEN n.owner_id = @uid THEN 'owner'
                  WHEN ns.permission = 'write' OR fs.permission = 'write' THEN 'write'
                  ELSE 'read'
                END AS permission
         FROM notes n
         LEFT JOIN note_shares ns ON ns.note_id = n.id AND ns.user_id = @uid
         LEFT JOIN folder_shares fs ON fs.folder_id = n.folder_id AND fs.user_id = @uid
         WHERE (n.owner_id = @uid OR ns.user_id = @uid OR fs.user_id = @uid)
           AND (
             n.version > @since
             OR (ns.version IS NOT NULL AND ns.version > @since)
             OR (fs.version IS NOT NULL AND fs.version > @since)
           )
         ORDER BY n.version ASC`
      )
      .all({ uid: authUser.id, since }) as Array<{
      id: string;
      owner_id: string;
      folder_id: string | null;
      title: string;
      content_json: string;
      plain_text: string;
      tags_json: string;
      is_pinned: number;
      created_at: number;
      updated_at: number;
      deleted_at: number | null;
      version: number;
      permission: 'owner' | 'read' | 'write';
    }>;

    // Shares visible to this user (for UI badges & management)
    const folderShares = db
      .prepare(
        `SELECT fs.folder_id, fs.user_id, fs.permission, u.username, u.display_name
         FROM folder_shares fs
         JOIN folders f ON f.id = fs.folder_id
         JOIN users u ON u.id = fs.user_id
         WHERE f.owner_id = @uid OR fs.user_id = @uid`
      )
      .all({ uid: authUser.id }) as Array<{
      folder_id: string;
      user_id: string;
      permission: 'read' | 'write';
      username: string;
      display_name: string;
    }>;

    const noteShares = db
      .prepare(
        `SELECT ns.note_id, ns.user_id, ns.permission, u.username, u.display_name
         FROM note_shares ns
         JOIN notes n ON n.id = ns.note_id
         JOIN users u ON u.id = ns.user_id
         WHERE n.owner_id = @uid OR ns.user_id = @uid`
      )
      .all({ uid: authUser.id }) as Array<{
      note_id: string;
      user_id: string;
      permission: 'read' | 'write';
      username: string;
      display_name: string;
    }>;

    return reply.send({
      serverSeq,
      folders: folders.map((f) => ({
        id: f.id,
        ownerId: f.owner_id,
        parentId: f.parent_id,
        name: f.name,
        icon: f.icon,
        color: f.color,
        sortOrder: f.sort_order,
        updatedAt: f.updated_at,
        deletedAt: f.deleted_at,
        version: f.version,
        permission: f.permission,
      })),
      notes: notes.map((n) => ({
        id: n.id,
        ownerId: n.owner_id,
        folderId: n.folder_id,
        title: n.title,
        contentJson: n.content_json,
        plainText: n.plain_text,
        tags: JSON.parse(n.tags_json || '[]'),
        isPinned: n.is_pinned === 1,
        createdAt: n.created_at,
        updatedAt: n.updated_at,
        deletedAt: n.deleted_at,
        version: n.version,
        permission: n.permission,
      })),
      folderShares: folderShares.map((s) => ({
        folderId: s.folder_id,
        userId: s.user_id,
        permission: s.permission,
        username: s.username,
        displayName: s.display_name,
      })),
      noteShares: noteShares.map((s) => ({
        noteId: s.note_id,
        userId: s.user_id,
        permission: s.permission,
        username: s.username,
        displayName: s.display_name,
      })),
    });
  });

  app.post('/api/sync/push', { preHandler: requireAuth }, async (request, reply) => {
    const authUser = getAuthUser(request);
    const parsed = syncPushSchema.safeParse(request.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: 'Invalid sync payload' });
    }

    const acceptedFolders: Array<{ id: string; version: number }> = [];
    const acceptedNotes: Array<{ id: string; version: number }> = [];
    const rejected: Array<{ type: 'folder' | 'note'; id: string; reason: string }> = [];
    const affectedUsers = new Set<string>([authUser.id]);

    const tx = db.transaction(() => {
      for (const f of parsed.data.folders) {
        const existing = db
          .prepare(`SELECT owner_id, updated_at FROM folders WHERE id = ?`)
          .get(f.id) as { owner_id: string; updated_at: number } | undefined;

        if (!existing) {
          const seq = nextSyncSeq(db);
          db.prepare(
            `INSERT INTO folders (id, owner_id, parent_id, name, icon, color, sort_order, updated_at, deleted_at, version)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).run(
            f.id,
            authUser.id,
            f.parentId ?? null,
            f.name,
            f.icon,
            f.color ?? null,
            f.sortOrder,
            f.updatedAt,
            f.deletedAt ?? null,
            seq
          );
          acceptedFolders.push({ id: f.id, version: seq });
        } else {
          if (!canWriteFolder(db, f.id, authUser.id)) {
            rejected.push({ type: 'folder', id: f.id, reason: 'forbidden' });
            continue;
          }
          if (f.updatedAt >= existing.updated_at) {
            const seq = nextSyncSeq(db);
            db.prepare(
              `UPDATE folders
               SET parent_id = ?, name = ?, icon = ?, color = ?, sort_order = ?, updated_at = ?, deleted_at = ?, version = ?
               WHERE id = ?`
            ).run(
              f.parentId ?? null,
              f.name,
              f.icon,
              f.color ?? null,
              f.sortOrder,
              f.updatedAt,
              f.deletedAt ?? null,
              seq,
              f.id
            );
            acceptedFolders.push({ id: f.id, version: seq });
            for (const uid of getUsersWithFolderAccess(db, f.id)) {
              affectedUsers.add(uid);
            }
          }
        }
      }

      for (const n of parsed.data.notes) {
        // Validate contentJson is valid JSON
        try {
          JSON.parse(n.contentJson);
        } catch {
          rejected.push({ type: 'note', id: n.id, reason: 'invalid_json' });
          continue;
        }

        const existing = db
          .prepare(`SELECT owner_id, folder_id, updated_at FROM notes WHERE id = ?`)
          .get(n.id) as { owner_id: string; folder_id: string | null; updated_at: number } | undefined;

        if (n.folderId) {
          if (!canWriteFolder(db, n.folderId, authUser.id)) {
            rejected.push({ type: 'note', id: n.id, reason: 'folder_forbidden' });
            continue;
          }
        }

        if (!existing) {
          const seq = nextSyncSeq(db);
          db.prepare(
            `INSERT INTO notes (id, owner_id, folder_id, title, content_json, plain_text, tags_json, is_pinned, created_at, updated_at, deleted_at, version)
             VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
          ).run(
            n.id,
            authUser.id,
            n.folderId ?? null,
            n.title,
            n.contentJson,
            n.plainText,
            JSON.stringify(n.tags),
            n.isPinned ? 1 : 0,
            n.createdAt,
            n.updatedAt,
            n.deletedAt ?? null,
            seq
          );
          acceptedNotes.push({ id: n.id, version: seq });
          for (const uid of getUsersWithNoteAccess(db, n.id)) {
            affectedUsers.add(uid);
          }
        } else {
          if (!canWriteNote(db, n.id, authUser.id)) {
            rejected.push({ type: 'note', id: n.id, reason: 'forbidden' });
            continue;
          }
          // Notify users who previously had access as well (e.g. if moved out of shared folder)
          for (const uid of getUsersWithNoteAccess(db, n.id)) {
            affectedUsers.add(uid);
          }
          if (n.updatedAt >= existing.updated_at) {
            const seq = nextSyncSeq(db);
            db.prepare(
              `UPDATE notes
               SET folder_id = ?, title = ?, content_json = ?, plain_text = ?, tags_json = ?,
                   is_pinned = ?, updated_at = ?, deleted_at = ?, version = ?
               WHERE id = ?`
            ).run(
              n.folderId ?? null,
              n.title,
              n.contentJson,
              n.plainText,
              JSON.stringify(n.tags),
              n.isPinned ? 1 : 0,
              n.updatedAt,
              n.deletedAt ?? null,
              seq,
              n.id
            );
            acceptedNotes.push({ id: n.id, version: seq });
            for (const uid of getUsersWithNoteAccess(db, n.id)) {
              affectedUsers.add(uid);
            }
          }
        }
      }
    });

    tx();

    const serverSeq = currentSyncSeq(db);
    if (acceptedFolders.length > 0 || acceptedNotes.length > 0) {
      hub.notifyUsers(affectedUsers, serverSeq);
    }

    return reply.send({
      serverSeq,
      acceptedFolders,
      acceptedNotes,
      rejected,
    });
  });

  // --- SHARES ---

  app.post('/api/shares/folder', { preHandler: requireAuth }, async (request, reply) => {
    const authUser = getAuthUser(request);
    const parsed = shareFolderSchema.safeParse(request.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: 'Invalid share payload' });
    }
    const { folderId, targetUserId, permission } = parsed.data;
    if (targetUserId === authUser.id) {
      return reply.code(400).send({ error: 'Cannot share with yourself' });
    }
    if (getFolderPermission(db, folderId, authUser.id) !== 'owner') {
      return reply.code(403).send({ error: 'Only the folder owner can manage shares' });
    }
    const targetExists = db.prepare(`SELECT id FROM users WHERE id = ?`).get(targetUserId);
    if (!targetExists) {
      return reply.code(404).send({ error: 'Target user not found' });
    }

    const seq = nextSyncSeq(db);
    db.prepare(
      `INSERT INTO folder_shares (folder_id, user_id, permission, created_at, version)
       VALUES (?, ?, ?, ?, ?)
       ON CONFLICT(folder_id, user_id) DO UPDATE SET permission = excluded.permission, version = excluded.version`
    ).run(folderId, targetUserId, permission, Date.now(), seq);

    hub.notifyUsers([authUser.id, targetUserId], seq);
    return reply.send({ ok: true, serverSeq: seq });
  });

  app.post('/api/shares/folder/remove', { preHandler: requireAuth }, async (request, reply) => {
    const authUser = getAuthUser(request);
    const parsed = unshareFolderSchema.safeParse(request.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: 'Invalid unshare payload' });
    }
    const { folderId, targetUserId } = parsed.data;
    const isOwner = getFolderPermission(db, folderId, authUser.id) === 'owner';
    if (!isOwner && authUser.id !== targetUserId) {
      return reply.code(403).send({ error: 'Not authorized to remove share' });
    }

    db.prepare(`DELETE FROM folder_shares WHERE folder_id = ? AND user_id = ?`).run(
      folderId,
      targetUserId
    );
    const seq = nextSyncSeq(db);
    hub.notifyUsers([authUser.id, targetUserId], seq);
    return reply.send({ ok: true, serverSeq: seq });
  });

  app.post('/api/shares/note', { preHandler: requireAuth }, async (request, reply) => {
    const authUser = getAuthUser(request);
    const parsed = shareNoteSchema.safeParse(request.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: 'Invalid share payload' });
    }
    const { noteId, targetUserId, permission } = parsed.data;
    if (targetUserId === authUser.id) {
      return reply.code(400).send({ error: 'Cannot share with yourself' });
    }
    if (getNotePermission(db, noteId, authUser.id) !== 'owner') {
      return reply.code(403).send({ error: 'Only the note owner can manage shares' });
    }
    const targetExists = db.prepare(`SELECT id FROM users WHERE id = ?`).get(targetUserId);
    if (!targetExists) {
      return reply.code(404).send({ error: 'Target user not found' });
    }

    const seq = nextSyncSeq(db);
    db.prepare(
      `INSERT INTO note_shares (note_id, user_id, permission, created_at, version)
       VALUES (?, ?, ?, ?, ?)
       ON CONFLICT(note_id, user_id) DO UPDATE SET permission = excluded.permission, version = excluded.version`
    ).run(noteId, targetUserId, permission, Date.now(), seq);

    hub.notifyUsers([authUser.id, targetUserId], seq);
    return reply.send({ ok: true, serverSeq: seq });
  });

  app.post('/api/shares/note/remove', { preHandler: requireAuth }, async (request, reply) => {
    const authUser = getAuthUser(request);
    const parsed = unshareNoteSchema.safeParse(request.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: 'Invalid unshare payload' });
    }
    const { noteId, targetUserId } = parsed.data;
    const isOwner = getNotePermission(db, noteId, authUser.id) === 'owner';
    if (!isOwner && authUser.id !== targetUserId) {
      return reply.code(403).send({ error: 'Not authorized to remove share' });
    }

    db.prepare(`DELETE FROM note_shares WHERE note_id = ? AND user_id = ?`).run(
      noteId,
      targetUserId
    );
    const seq = nextSyncSeq(db);
    hub.notifyUsers([authUser.id, targetUserId], seq);
    return reply.send({ ok: true, serverSeq: seq });
  });

  // --- MEDIA ---

  app.post('/api/media/upload', { preHandler: requireAuth }, async (request, reply) => {
    const authUser = getAuthUser(request);
    const file = await request.file();
    if (!file) {
      return reply.code(400).send({ error: 'No file provided' });
    }

    const allowedImageMimes = new Set(['image/png', 'image/jpeg', 'image/webp', 'image/gif']);
    const isPdf = file.mimetype === 'application/pdf';
    if (!allowedImageMimes.has(file.mimetype) && !isPdf) {
      return reply.code(415).send({ error: 'Unsupported file format' });
    }

    const noteIdField = file.fields?.noteId;
    let noteId: string | null = null;
    if (noteIdField && 'value' in noteIdField && typeof noteIdField.value === 'string') {
      if (!UUID_REGEX.test(noteIdField.value)) {
        return reply.code(400).send({ error: 'Invalid noteId' });
      }
      if (!canWriteNote(db, noteIdField.value, authUser.id)) {
        return reply.code(403).send({ error: 'Cannot attach media to this note' });
      }
      noteId = noteIdField.value;
    }

    const rawBuffer = await file.toBuffer();
    if (rawBuffer.length === 0 || rawBuffer.length > config.maxUploadBytes) {
      return reply.code(400).send({ error: 'Invalid file size' });
    }

    const mediaId = crypto.randomUUID();
    let finalBuffer: Buffer;
    let finalMime: string;
    let storageName: string;

    if (isPdf) {
      // Validate PDF magic header ("%PDF-")
      if (rawBuffer.length < 5 || rawBuffer.subarray(0, 5).toString('ascii') !== '%PDF-') {
        return reply.code(400).send({ error: 'Invalid PDF file' });
      }
      finalBuffer = rawBuffer;
      finalMime = 'application/pdf';
      storageName = `${mediaId}.pdf`;
    } else {
      // Re-encode via sharp: validates true image magic/structure, strips EXIF, converts to WebP
      try {
        finalBuffer = await sharp(rawBuffer)
          .rotate()
          .resize({ width: 2048, height: 2048, fit: 'inside', withoutEnlargement: true })
          .webp({ quality: 84 })
          .toBuffer();
      } catch {
        return reply.code(400).send({ error: 'Invalid or corrupted image file' });
      }
      finalMime = 'image/webp';
      storageName = `${mediaId}.webp`;
    }

    const targetPath = resolveMediaPath(config.mediaDir, storageName);
    await fs.writeFile(targetPath, finalBuffer, { mode: 0o600 });

    db.prepare(
      `INSERT INTO media (id, owner_id, note_id, mime_type, size_bytes, storage_name, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?)`
    ).run(mediaId, authUser.id, noteId, finalMime, finalBuffer.length, storageName, Date.now());

    return reply.code(201).send({
      id: mediaId,
      mimeType: finalMime,
      sizeBytes: finalBuffer.length,
    });
  });

  app.get('/api/media/:id', { preHandler: requireAuth }, async (request, reply) => {
    const authUser = getAuthUser(request);
    const params = request.params as { id?: string };
    const mediaId = params.id ?? '';
    if (!UUID_REGEX.test(mediaId)) {
      return reply.code(400).send({ error: 'Invalid media ID' });
    }

    if (!canReadMedia(db, mediaId, authUser.id)) {
      return reply.code(404).send({ error: 'Media not found' });
    }

    const row = db
      .prepare(`SELECT mime_type, storage_name FROM media WHERE id = ?`)
      .get(mediaId) as { mime_type: string; storage_name: string } | undefined;
    if (!row) {
      return reply.code(404).send({ error: 'Media not found' });
    }

    try {
      const targetPath = resolveMediaPath(config.mediaDir, row.storage_name);
      const bytes = await fs.readFile(targetPath);
      const disposition = row.mime_type === 'application/pdf' ? 'attachment' : 'inline';
      return reply
        .header('Content-Type', row.mime_type)
        .header('X-Content-Type-Options', 'nosniff')
        .header('Content-Disposition', `${disposition}; filename="${path.basename(row.storage_name)}"`)
        .header('Cache-Control', 'private, max-age=86400')
        .send(bytes);
    } catch {
      return reply.code(404).send({ error: 'Media file missing' });
    }
  });

  // --- WEBSOCKET (Authenticated via first message, never URL query params) ---

  app.get('/ws', { websocket: true }, (socket) => {
    let authenticated = false;
    const authTimer = setTimeout(() => {
      if (!authenticated) {
        socket.close(4001, 'Authentication timeout');
      }
    }, 5000);

    socket.on('message', (raw: Buffer | ArrayBuffer | Buffer[]) => {
      if (authenticated) {
        return;
      }
      try {
        const text = raw.toString();
        const msg = JSON.parse(text) as { type?: string; token?: string };
        if (msg.type === 'auth' && typeof msg.token === 'string') {
          const user = verifyAccessToken(msg.token, db, config.jwtSecret);
          if (user) {
            authenticated = true;
            clearTimeout(authTimer);
            hub.register(socket, user.id);
            socket.send(
              JSON.stringify({ type: 'auth_ok', seq: currentSyncSeq(db), userId: user.id })
            );
            return;
          }
        }
      } catch {
        // invalid payload
      }
      clearTimeout(authTimer);
      socket.close(4003, 'Unauthorized');
    });

    socket.on('close', () => clearTimeout(authTimer));
  });

  return {
    app,
    db,
    hub,
    close: async () => {
      hub.closeAll();
      await app.close();
      db.close();
    },
  };
}
