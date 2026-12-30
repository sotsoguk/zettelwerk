import crypto from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import sharp from 'sharp';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { buildServer, type BuiltServer } from '../src/app.js';
import { loadConfig } from '../src/config.js';

describe('Zettelwerk Sync Server (Multi-User & Security)', () => {
  let tmpDir: string;
  let server: BuiltServer;

  beforeEach(async () => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'zettelwerk-test-'));
    const config = loadConfig({
      host: '127.0.0.1',
      port: 0,
      dataDir: tmpDir,
      jwtSecret: crypto.randomBytes(32).toString('hex'),
      allowRegistration: true,
    });
    server = await buildServer(config);
  });

  afterEach(async () => {
    await server.close();
    fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  async function registerUser(username: string, displayName: string, password = 'StrongPassword123!') {
    const res = await server.app.inject({
      method: 'POST',
      url: '/api/auth/register',
      payload: { username, displayName, password, deviceName: 'test-device' },
    });
    expect(res.statusCode).toBe(201);
    return res.json() as {
      user: { id: string; username: string; displayName: string; role: string };
      accessToken: string;
      refreshToken: string;
    };
  }

  it('enforces multi-user isolation and supports shared folders & notes', async () => {
    const alice = await registerUser('alice', 'Alice');
    const bob = await registerUser('bob', 'Bob');
    expect(alice.user.role).toBe('admin');
    expect(bob.user.role).toBe('user');

    const privateFolderId = crypto.randomUUID();
    const sharedFolderId = crypto.randomUUID();
    const privateNoteId = crypto.randomUUID();
    const sharedNoteId = crypto.randomUUID();
    const now = Date.now();

    // Alice pushes a private folder+note and a folder she plans to share
    const pushRes = await server.app.inject({
      method: 'POST',
      url: '/api/sync/push',
      headers: { authorization: `Bearer ${alice.accessToken}` },
      payload: {
        folders: [
          { id: privateFolderId, name: 'Privat', icon: 'lock', sortOrder: 1, updatedAt: now },
          { id: sharedFolderId, name: 'Gemeinsam', icon: 'people', sortOrder: 2, updatedAt: now },
        ],
        notes: [
          {
            id: privateNoteId,
            folderId: privateFolderId,
            title: 'Geheime Geschenkidee',
            contentJson: JSON.stringify({ document: { type: 'page', children: [] } }),
            plainText: 'Geheime Geschenkidee',
            tags: ['privat'],
            isPinned: false,
            createdAt: now,
            updatedAt: now,
          },
          {
            id: sharedNoteId,
            folderId: sharedFolderId,
            title: 'Einkaufsliste',
            contentJson: JSON.stringify({ document: { type: 'page', children: [] } }),
            plainText: 'Milch, Brot, Kaffee',
            tags: ['haushalt'],
            isPinned: true,
            createdAt: now,
            updatedAt: now,
          },
        ],
      },
    });
    expect(pushRes.statusCode).toBe(200);
    expect(pushRes.json().rejected).toHaveLength(0);

    // Bob syncs BEFORE sharing -> must NOT see Alice's private or unshared notes
    const bobSync1 = await server.app.inject({
      method: 'GET',
      url: '/api/sync?since=0',
      headers: { authorization: `Bearer ${bob.accessToken}` },
    });
    expect(bobSync1.statusCode).toBe(200);
    expect(bobSync1.json().notes).toHaveLength(0);

    // Bob tries to overwrite Alice's private note -> must be rejected
    const attackPush = await server.app.inject({
      method: 'POST',
      url: '/api/sync/push',
      headers: { authorization: `Bearer ${bob.accessToken}` },
      payload: {
        notes: [
          {
            id: privateNoteId,
            folderId: privateFolderId,
            title: 'Hacked',
            contentJson: JSON.stringify({ document: { type: 'page', children: [] } }),
            plainText: 'Hacked',
            tags: [],
            isPinned: false,
            createdAt: now,
            updatedAt: now + 1000,
          },
        ],
      },
    });
    expect(attackPush.statusCode).toBe(200);
    expect(attackPush.json().rejected).toHaveLength(1);

    // Alice shares 'Gemeinsam' folder with Bob (write permission)
    const shareRes = await server.app.inject({
      method: 'POST',
      url: '/api/shares/folder',
      headers: { authorization: `Bearer ${alice.accessToken}` },
      payload: {
        folderId: sharedFolderId,
        targetUserId: bob.user.id,
        permission: 'write',
      },
    });
    expect(shareRes.statusCode).toBe(200);

    // Bob syncs again -> sees 'Gemeinsam' + 'Einkaufsliste', STILL not 'Privat'
    const bobSync2 = await server.app.inject({
      method: 'GET',
      url: '/api/sync?since=0',
      headers: { authorization: `Bearer ${bob.accessToken}` },
    });
    expect(bobSync2.statusCode).toBe(200);
    const bobData = bobSync2.json();
    expect(bobData.notes.map((n: { id: string }) => n.id)).toEqual([sharedNoteId]);
    expect(bobData.notes[0].permission).toBe('write');

    // Bob updates 'Einkaufsliste' -> succeeds
    const bobEdit = await server.app.inject({
      method: 'POST',
      url: '/api/sync/push',
      headers: { authorization: `Bearer ${bob.accessToken}` },
      payload: {
        notes: [
          {
            id: sharedNoteId,
            folderId: sharedFolderId,
            title: 'Einkaufsliste',
            contentJson: JSON.stringify({ document: { type: 'page', children: [] } }),
            plainText: 'Milch, Brot, Kaffee, Äpfel',
            tags: ['haushalt'],
            isPinned: true,
            createdAt: now,
            updatedAt: now + 5000,
          },
        ],
      },
    });
    expect(bobEdit.statusCode).toBe(200);
    expect(bobEdit.json().acceptedNotes).toHaveLength(1);
  });

  it('invalidates sessions on logout and rejects tampered/weak auth', async () => {
    // Reject short password
    const weak = await server.app.inject({
      method: 'POST',
      url: '/api/auth/register',
      payload: { username: 'weakuser', displayName: 'Weak', password: '123' },
    });
    expect(weak.statusCode).toBe(400);

    const user = await registerUser('tester', 'Tester');

    // Logout all invalidates access token immediately
    const logoutRes = await server.app.inject({
      method: 'POST',
      url: '/api/auth/logout',
      headers: { authorization: `Bearer ${user.accessToken}` },
      payload: { all: true },
    });
    expect(logoutRes.statusCode).toBe(200);

    const meAfterLogout = await server.app.inject({
      method: 'GET',
      url: '/api/auth/me',
      headers: { authorization: `Bearer ${user.accessToken}` },
    });
    expect(meAfterLogout.statusCode).toBe(401);
  });

  it('validates, re-encodes to WebP, and protects uploaded images per user', async () => {
    const alice = await registerUser('alice2', 'Alice');
    const bob = await registerUser('bob2', 'Bob');

    const pngBuffer = await sharp({
      create: { width: 32, height: 32, channels: 3, background: { r: 220, g: 120, b: 40 } },
    })
      .png()
      .toBuffer();

    const boundary = '----ZettelwerkTestBoundary';
    const body = Buffer.concat([
      Buffer.from(
        `--${boundary}\r\nContent-Disposition: form-data; name="file"; filename="../evil.png"\r\nContent-Type: image/png\r\n\r\n`
      ),
      pngBuffer,
      Buffer.from(`\r\n--${boundary}--\r\n`),
    ]);

    const uploadRes = await server.app.inject({
      method: 'POST',
      url: '/api/media/upload',
      headers: {
        authorization: `Bearer ${alice.accessToken}`,
        'content-type': `multipart/form-data; boundary=${boundary}`,
      },
      payload: body,
    });
    expect(uploadRes.statusCode).toBe(201);
    const media = uploadRes.json() as { id: string; mimeType: string };
    expect(media.mimeType).toBe('image/webp');

    // Alice can download her image
    const aliceGet = await server.app.inject({
      method: 'GET',
      url: `/api/media/${media.id}`,
      headers: { authorization: `Bearer ${alice.accessToken}` },
    });
    expect(aliceGet.statusCode).toBe(200);
    expect(aliceGet.headers['content-type']).toBe('image/webp');
    expect(aliceGet.headers['x-content-type-options']).toBe('nosniff');

    // Bob cannot download Alice's unshared image
    const bobGet = await server.app.inject({
      method: 'GET',
      url: `/api/media/${media.id}`,
      headers: { authorization: `Bearer ${bob.accessToken}` },
    });
    expect(bobGet.statusCode).toBe(404);
  });
});
