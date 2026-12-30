import type { ZettelDatabase } from './db.js';

export type SharePermission = 'read' | 'write';

export function getFolderPermission(
  db: ZettelDatabase,
  folderId: string,
  userId: string
): 'owner' | SharePermission | null {
  const folder = db
    .prepare(`SELECT owner_id FROM folders WHERE id = ?`)
    .get(folderId) as { owner_id: string } | undefined;

  if (!folder) return null;
  if (folder.owner_id === userId) return 'owner';

  const share = db
    .prepare(`SELECT permission FROM folder_shares WHERE folder_id = ? AND user_id = ?`)
    .get(folderId, userId) as { permission: SharePermission } | undefined;

  return share?.permission ?? null;
}

export function getNotePermission(
  db: ZettelDatabase,
  noteId: string,
  userId: string
): 'owner' | SharePermission | null {
  const note = db
    .prepare(`SELECT owner_id, folder_id FROM notes WHERE id = ?`)
    .get(noteId) as { owner_id: string; folder_id: string | null } | undefined;

  if (!note) return null;
  if (note.owner_id === userId) return 'owner';

  let best: SharePermission | null = null;

  const noteShare = db
    .prepare(`SELECT permission FROM note_shares WHERE note_id = ? AND user_id = ?`)
    .get(noteId, userId) as { permission: SharePermission } | undefined;

  if (noteShare) {
    best = noteShare.permission;
  }

  if (note.folder_id && best !== 'write') {
    const folderShare = db
      .prepare(`SELECT permission FROM folder_shares WHERE folder_id = ? AND user_id = ?`)
      .get(note.folder_id, userId) as { permission: SharePermission } | undefined;

    if (folderShare) {
      if (folderShare.permission === 'write' || best === null) {
        best = folderShare.permission;
      }
    }
  }

  return best;
}

export function canReadFolder(db: ZettelDatabase, folderId: string, userId: string): boolean {
  return getFolderPermission(db, folderId, userId) !== null;
}

export function canWriteFolder(db: ZettelDatabase, folderId: string, userId: string): boolean {
  const perm = getFolderPermission(db, folderId, userId);
  return perm === 'owner' || perm === 'write';
}

export function canReadNote(db: ZettelDatabase, noteId: string, userId: string): boolean {
  return getNotePermission(db, noteId, userId) !== null;
}

export function canWriteNote(db: ZettelDatabase, noteId: string, userId: string): boolean {
  const perm = getNotePermission(db, noteId, userId);
  return perm === 'owner' || perm === 'write';
}

export function canReadMedia(db: ZettelDatabase, mediaId: string, userId: string): boolean {
  const media = db
    .prepare(`SELECT owner_id, note_id FROM media WHERE id = ?`)
    .get(mediaId) as { owner_id: string; note_id: string | null } | undefined;

  if (!media) return false;
  if (media.owner_id === userId) return true;
  if (media.note_id) {
    return canReadNote(db, media.note_id, userId);
  }
  return false;
}

export function getUsersWithFolderAccess(db: ZettelDatabase, folderId: string): string[] {
  const ids = new Set<string>();
  const folder = db
    .prepare(`SELECT owner_id FROM folders WHERE id = ?`)
    .get(folderId) as { owner_id: string } | undefined;
  if (folder) ids.add(folder.owner_id);

  const shares = db
    .prepare(`SELECT user_id FROM folder_shares WHERE folder_id = ?`)
    .all(folderId) as Array<{ user_id: string }>;
  for (const s of shares) ids.add(s.user_id);

  return Array.from(ids);
}

export function getUsersWithNoteAccess(db: ZettelDatabase, noteId: string): string[] {
  const ids = new Set<string>();
  const note = db
    .prepare(`SELECT owner_id, folder_id FROM notes WHERE id = ?`)
    .get(noteId) as { owner_id: string; folder_id: string | null } | undefined;
  if (!note) return [];

  ids.add(note.owner_id);

  const noteShares = db
    .prepare(`SELECT user_id FROM note_shares WHERE note_id = ?`)
    .all(noteId) as Array<{ user_id: string }>;
  for (const s of noteShares) ids.add(s.user_id);

  if (note.folder_id) {
    for (const uid of getUsersWithFolderAccess(db, note.folder_id)) {
      ids.add(uid);
    }
  }

  return Array.from(ids);
}
