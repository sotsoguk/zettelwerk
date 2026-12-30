import 'package:flutter/material.dart';
import '../../models/entities.dart';
import '../../state/app_controller.dart';

class ShareDialog extends StatefulWidget {
  final AppController controller;
  final String targetId;
  final String targetTitle;
  final bool isFolder;

  const ShareDialog({
    super.key,
    required this.controller,
    required this.targetId,
    required this.targetTitle,
    required this.isFolder,
  });

  @override
  State<ShareDialog> createState() => _ShareDialogState();
}

class _ShareDialogState extends State<ShareDialog> {
  List<UserAccount> _users = [];
  List<ShareEntry> _shares = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final allUsers = await widget.controller.sync.fetchUsers();
      final meId = widget.controller.currentUser?.id;
      final shares = widget.isFolder
          ? await widget.controller.db.getFolderShares(widget.targetId)
          : await widget.controller.db.getNoteShares(widget.targetId);
      setState(() {
        _users = allUsers.where((u) => u.id != meId).toList();
        _shares = shares;
      });
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setShare(UserAccount user, String? permission) async {
    setState(() => _loading = true);
    try {
      if (permission == null) {
        if (widget.isFolder) {
          await widget.controller.sync.unshareFolder(widget.targetId, user.id);
        } else {
          await widget.controller.sync.unshareNote(widget.targetId, user.id);
        }
      } else {
        if (widget.isFolder) {
          await widget.controller.sync.shareFolder(widget.targetId, user.id, permission);
        } else {
          await widget.controller.sync.shareNote(widget.targetId, user.id, permission);
        }
      }
      await widget.controller.syncNow();
      await _load();
    } catch (e) {
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text('${widget.isFolder ? 'Ordner' : 'Notiz'} teilen: ${widget.targetTitle}'),
      content: SizedBox(
        width: 380,
        child: !widget.controller.isAuthenticated
            ? const Text('Bitte zuerst mit deinem NAS-Sync-Server anmelden, um Inhalte zu teilen.')
            : _loading
                ? const SizedBox(
                    height: 100,
                    child: Center(child: CircularProgressIndicator()),
                  )
                : _error != null
                    ? Text(_error!, style: TextStyle(color: scheme.error))
                    : _users.isEmpty
                        ? const Text(
                            'Noch keine weiteren Konten auf dem Server. Lege z. B. das Konto deiner Frau an, um Ordner oder Notizen zu teilen.',
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final user in _users) _buildUserRow(user),
                            ],
                          ),
      ),
      actions: [
        FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Fertig')),
      ],
    );
  }

  Widget _buildUserRow(UserAccount user) {
    final current = _shares.where((s) => s.userId == user.id).firstOrNull;
    final perm = current?.permission; // null | 'read' | 'write'

    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(user.displayName),
      subtitle: Text('@${user.username}'),
      trailing: DropdownButton<String?>(
        value: perm,
        underline: const SizedBox.shrink(),
        items: const [
          DropdownMenuItem(value: null, child: Text('Kein Zugriff')),
          DropdownMenuItem(value: 'read', child: Text('Lesen')),
          DropdownMenuItem(value: 'write', child: Text('Bearbeiten')),
        ],
        onChanged: (next) => _setShare(user, next),
      ),
    );
  }
}
