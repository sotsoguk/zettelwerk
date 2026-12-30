import { Action, ActionPanel, getPreferenceValues, Icon, List } from "@raycast/api";
import { usePromise } from "@raycast/utils";
import { useState } from "react";
import { queryNotes, resolveDefaultDbPath } from "./db";

interface Preferences {
  dbPath?: string;
}

export default function SearchNotesCommand() {
  const prefs = getPreferenceValues<Preferences>();
  const dbPath = resolveDefaultDbPath(prefs.dbPath);
  const [searchText, setSearchText] = useState("");

  const { data: notes = [], isLoading } = usePromise(
    async (q: string) => queryNotes(dbPath, q),
    [searchText],
    { keepPreviousData: true }
  );

  return (
    <List
      isLoading={isLoading}
      searchBarPlaceholder="Zettelwerk durchsuchen..."
      onSearchTextChange={setSearchText}
      throttle
    >
      {notes.map((note) => {
        const preview = note.plain_text.replace(/\s+/g, " ").trim().slice(0, 90);
        const deepLink = `zettelwerk://note/${encodeURIComponent(note.id)}`;
        return (
          <List.Item
            key={note.id}
            icon={note.is_pinned ? Icon.Pin : Icon.Document}
            title={note.title || "Unbenannte Notiz"}
            subtitle={preview}
            accessories={[
              ...(note.folder_name ? [{ tag: note.folder_name }] : []),
              { date: new Date(note.updated_at) },
            ]}
            actions={
              <ActionPanel>
                <Action.OpenInBrowser title="In Zettelwerk öffnen" url={deepLink} />
                <Action.CopyToClipboard title="Text kopieren" content={note.plain_text} />
                <Action.CopyToClipboard title="Deep-Link kopieren" content={deepLink} />
              </ActionPanel>
            }
          />
        );
      })}
      <List.EmptyView
        icon={Icon.MagnifyingGlass}
        title={searchText ? "Keine Notizen gefunden" : "Noch keine lokalen Notizen"}
        description={`Datenbank: ${dbPath}`}
      />
    </List>
  );
}
