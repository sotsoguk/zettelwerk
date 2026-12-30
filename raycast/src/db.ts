import { execFile } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

export interface RaycastNote {
  id: string;
  title: string;
  plain_text: string;
  folder_name: string | null;
  tags_json: string;
  is_pinned: number;
  updated_at: number;
}

export function resolveDefaultDbPath(customPath?: string): string {
  if (customPath && customPath.trim().length > 0) {
    return path.resolve(customPath.trim().replace(/^~/, os.homedir()));
  }
  if (process.platform === "darwin") {
    return path.join(
      os.homedir(),
      "Library",
      "Application Support",
      "uk.sotsog.zettelwerk",
      "zettelwerk.db"
    );
  }
  if (process.platform === "win32") {
    const appData = process.env.APPDATA || path.join(os.homedir(), "AppData", "Roaming");
    return path.join(appData, "uk.sotsog.zettelwerk", "zettelwerk.db");
  }
  return path.join(os.homedir(), ".local", "share", "zettelwerk", "zettelwerk.db");
}

function escapeSqlLiteral(value: string): string {
  return value.replace(/'/g, "''");
}

export async function queryNotes(dbPath: string, query: string): Promise<RaycastNote[]> {
  if (!fs.existsSync(dbPath)) {
    return [];
  }

  const trimmed = query.trim();
  let sql: string;

  if (trimmed.length === 0) {
    sql = `
      SELECT n.id, n.title, n.plain_text, f.name AS folder_name, n.tags_json, n.is_pinned, n.updated_at
      FROM notes n
      LEFT JOIN folders f ON f.id = n.folder_id
      WHERE n.deleted_at IS NULL
      ORDER BY n.is_pinned DESC, n.updated_at DESC
      LIMIT 40;
    `;
  } else {
    const ftsQuery = trimmed
      .split(/\s+/)
      .filter(Boolean)
      .map((term) => `"${escapeSqlLiteral(term.replace(/"/g, ""))}"*`)
      .join(" AND ");

    sql = `
      SELECT n.id, n.title, n.plain_text, f.name AS folder_name, n.tags_json, n.is_pinned, n.updated_at
      FROM notes_fts fts
      JOIN notes n ON n.id = fts.note_id
      LEFT JOIN folders f ON f.id = n.folder_id
      WHERE notes_fts MATCH '${ftsQuery}' AND n.deleted_at IS NULL
      ORDER BY n.is_pinned DESC, n.updated_at DESC
      LIMIT 40;
    `;
  }

  const sqliteBin = process.platform === "win32" ? "sqlite3.exe" : "sqlite3";
  const { stdout } = await execFileAsync(sqliteBin, ["-readonly", "-json", dbPath, sql], {
    timeout: 3000,
    maxBuffer: 4 * 1024 * 1024,
  });

  if (!stdout.trim()) return [];
  return JSON.parse(stdout) as RaycastNote[];
}
