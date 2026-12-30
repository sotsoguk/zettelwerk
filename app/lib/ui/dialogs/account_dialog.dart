import 'package:flutter/material.dart';
import '../../state/app_controller.dart';

class AccountDialog extends StatefulWidget {
  final AppController controller;

  const AccountDialog({super.key, required this.controller});

  @override
  State<AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends State<AccountDialog> {
  bool _isRegister = false;
  bool _loading = false;
  String? _error;

  late final TextEditingController _serverCtrl;
  final _usernameCtrl = TextEditingController();
  final _displayNameCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _serverCtrl = TextEditingController(
      text: widget.controller.sync.serverUrl ?? 'http://192.168.1.159:8787',
    );
  }

  @override
  void dispose() {
    _serverCtrl.dispose();
    _usernameCtrl.dispose();
    _displayNameCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_isRegister) {
        await widget.controller.registerAndSync(
          serverUrl: _serverCtrl.text,
          username: _usernameCtrl.text,
          displayName: _displayNameCtrl.text.trim().isEmpty
              ? _usernameCtrl.text.trim()
              : _displayNameCtrl.text.trim(),
          password: _passwordCtrl.text,
        );
      } else {
        await widget.controller.loginAndSync(
          serverUrl: _serverCtrl.text,
          username: _usernameCtrl.text,
          password: _passwordCtrl.text,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.controller.currentUser;
    final scheme = Theme.of(context).colorScheme;

    if (user != null) {
      return AlertDialog(
        title: const Text('Zettelwerk-Konto'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: scheme.primaryContainer,
                child: Text(
                  user.displayName.isNotEmpty ? user.displayName[0].toUpperCase() : '?',
                  style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.bold),
                ),
              ),
              title: Text(user.displayName),
              subtitle: Text('@${user.username} (${user.role})'),
            ),
            const SizedBox(height: 8),
            Text(
              'Server: ${widget.controller.sync.serverUrl ?? '-'}',
              style: TextStyle(fontSize: 13, color: scheme.onSurface.withValues(alpha: 0.7)),
            ),
            if (widget.controller.lastSyncError != null) ...[
              const SizedBox(height: 8),
              Text(
                'Letzter Fehler: ${widget.controller.lastSyncError}',
                style: TextStyle(fontSize: 12, color: scheme.error),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await widget.controller.syncNow();
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Jetzt synchronisieren'),
          ),
          TextButton(
            onPressed: () async {
              await widget.controller.logout();
              if (context.mounted) Navigator.pop(context);
            },
            child: Text('Abmelden', style: TextStyle(color: scheme.error)),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Schließen'),
          ),
        ],
      );
    }

    return AlertDialog(
      title: Text(_isRegister ? 'Neues Konto anlegen' : 'Mit NAS verbinden'),
      content: SingleChildScrollView(
        child: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _serverCtrl,
                decoration: const InputDecoration(
                  labelText: 'Server-URL (NAS / Docker)',
                  hintText: 'https://zettel.example.com',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _usernameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Benutzername',
                  hintText: 'z. B. stefan oder anna',
                  border: OutlineInputBorder(),
                ),
              ),
              if (_isRegister) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _displayNameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Anzeigename',
                    hintText: 'z. B. Stefan',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _passwordCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Passwort (mind. 8 Zeichen)',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => _loading ? null : _submit(),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(_error!, style: TextStyle(color: scheme.error, fontSize: 13)),
              ],
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() {
                    _isRegister = !_isRegister;
                    _error = null;
                  }),
                  child: Text(
                    _isRegister
                        ? 'Bereits ein Konto? Anmelden'
                        : 'Noch kein Konto? Registrieren',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(
          onPressed: _loading ? null : _submit,
          child: _loading
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(_isRegister ? 'Registrieren' : 'Anmelden'),
        ),
      ],
    );
  }
}
