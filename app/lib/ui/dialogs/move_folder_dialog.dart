import 'package:flutter/material.dart';
import '../../models/entities.dart';
import '../../state/app_controller.dart';

Future<void> showMoveToFolderSheet({
  required BuildContext context,
  required AppController controller,
  required NoteModel note,
}) async {
  final folders = controller.folders.where((f) => f.canWrite).toList();
  final scheme = Theme.of(context).colorScheme;

  final chosen = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(
            leading: Icon(Icons.drive_file_move_outlined),
            title: Text('In Ordner verschieben', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.notes_rounded),
            title: const Text('Kein Ordner (Allgemein)'),
            trailing: note.folderId == null
                ? Icon(Icons.check, color: scheme.primary)
                : null,
            onTap: () => Navigator.pop(ctx, '__none__'),
          ),
          for (final folder in folders)
            ListTile(
              leading: Icon(
                folder.isSharedWithMe ? Icons.folder_shared_outlined : Icons.folder_outlined,
              ),
              title: Text(folder.name),
              trailing: note.folderId == folder.id
                  ? Icon(Icons.check, color: scheme.primary)
                  : null,
              onTap: () => Navigator.pop(ctx, folder.id),
            ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );

  if (chosen == null) return;
  final targetId = chosen == '__none__' ? null : chosen;
  await controller.moveNoteToFolder(note, targetId);
}
