import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../models/entities.dart';

class SyncPullResult {
  final int serverSeq;
  final List<FolderModel> folders;
  final List<NoteModel> notes;
  final List<ShareEntry> folderShares;
  final List<ShareEntry> noteShares;

  const SyncPullResult({
    required this.serverSeq,
    required this.folders,
    required this.notes,
    required this.folderShares,
    required this.noteShares,
  });
}

class SyncService {
  static const _kAccessToken = 'zw_access_token';
  static const _kRefreshToken = 'zw_refresh_token';
  static const _kServerUrl = 'zw_server_url';
  static const _kUserJson = 'zw_user_json';
  static const _kLastSeq = 'zw_last_seq';

  final FlutterSecureStorage _secure = const FlutterSecureStorage();
  final http.Client _http = http.Client();

  String? _serverUrl;
  String? _accessToken;
  String? _refreshToken;
  UserAccount? _currentUser;
  int _lastSeq = 0;

  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSub;
  Timer? _reconnectTimer;
  void Function(int seq)? onRemoteChange;
  void Function(SyncConnectionState state)? onConnectionStateChanged;

  String? get serverUrl => _serverUrl;
  UserAccount? get currentUser => _currentUser;
  bool get isAuthenticated => _serverUrl != null && _accessToken != null && _currentUser != null;
  int get lastSeq => _lastSeq;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _serverUrl = prefs.getString(_kServerUrl);
    _lastSeq = prefs.getInt(_kLastSeq) ?? 0;
    final userStr = prefs.getString(_kUserJson);
    if (userStr != null) {
      try {
        _currentUser = UserAccount.fromJson(jsonDecode(userStr) as Map<String, dynamic>);
      } catch (_) {
        _currentUser = null;
      }
    }
    try {
      _accessToken = await _secure.read(key: _kAccessToken);
      _refreshToken = await _secure.read(key: _kRefreshToken);
    } catch (_) {
      // Fallback gracefully if secure storage is unavailable in headless tests
    }
  }

  String _normalizeUrl(String raw) {
    var trimmed = raw.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  String get _deviceName {
    if (Platform.isAndroid) return 'Android';
    if (Platform.isMacOS) return 'macOS';
    if (Platform.isWindows) return 'Windows';
    return 'Desktop';
  }

  Future<UserAccount> register({
    required String serverUrl,
    required String username,
    required String displayName,
    required String password,
  }) async {
    final base = _normalizeUrl(serverUrl);
    final res = await _http.post(
      Uri.parse('$base/api/auth/register'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'username': username.trim().toLowerCase(),
        'displayName': displayName.trim(),
        'password': password,
        'deviceName': _deviceName,
      }),
    );
    if (res.statusCode != 201) {
      throw Exception(_extractError(res.body, 'Registrierung fehlgeschlagen'));
    }
    return _saveAuthResponse(base, jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<UserAccount> login({
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    final base = _normalizeUrl(serverUrl);
    final res = await _http.post(
      Uri.parse('$base/api/auth/login'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'username': username.trim().toLowerCase(),
        'password': password,
        'deviceName': _deviceName,
      }),
    );
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Anmeldung fehlgeschlagen'));
    }
    return _saveAuthResponse(base, jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<void> logout({bool allDevices = false}) async {
    disconnectWebSocket();
    if (_serverUrl != null && _accessToken != null) {
      try {
        await _http.post(
          Uri.parse('$_serverUrl/api/auth/logout'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $_accessToken',
          },
          body: jsonEncode({
            'refreshToken': _refreshToken,
            'all': allDevices,
          }),
        );
      } catch (_) {
        // Ignore network errors during local logout
      }
    }
    _accessToken = null;
    _refreshToken = null;
    _currentUser = null;
    _lastSeq = 0;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kUserJson);
    await prefs.remove(_kLastSeq);
    try {
      await _secure.delete(key: _kAccessToken);
      await _secure.delete(key: _kRefreshToken);
    } catch (_) {}
    onConnectionStateChanged?.call(SyncConnectionState.offline);
  }

  Future<UserAccount> _saveAuthResponse(String base, Map<String, dynamic> data) async {
    _serverUrl = base;
    _accessToken = data['accessToken'] as String;
    _refreshToken = data['refreshToken'] as String;
    _currentUser = UserAccount.fromJson(data['user'] as Map<String, dynamic>);
    _lastSeq = 0;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kServerUrl, base);
    await prefs.setString(_kUserJson, jsonEncode(_currentUser!.toJson()));
    await prefs.setInt(_kLastSeq, 0);
    try {
      await _secure.write(key: _kAccessToken, value: _accessToken);
      await _secure.write(key: _kRefreshToken, value: _refreshToken);
    } catch (_) {}
    return _currentUser!;
  }

  Future<bool> _refreshSession() async {
    if (_serverUrl == null || _refreshToken == null) return false;
    try {
      final res = await _http.post(
        Uri.parse('$_serverUrl/api/auth/refresh'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'refreshToken': _refreshToken,
          'deviceName': _deviceName,
        }),
      );
      if (res.statusCode != 200) return false;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      _accessToken = data['accessToken'] as String;
      _refreshToken = data['refreshToken'] as String;
      try {
        await _secure.write(key: _kAccessToken, value: _accessToken);
        await _secure.write(key: _kRefreshToken, value: _refreshToken);
      } catch (_) {}
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<http.Response> _authorizedGet(String path) async {
    if (!isAuthenticated) throw Exception('Not authenticated');
    var res = await _http.get(
      Uri.parse('$_serverUrl$path'),
      headers: {'Authorization': 'Bearer $_accessToken'},
    );
    if (res.statusCode == 401 && await _refreshSession()) {
      res = await _http.get(
        Uri.parse('$_serverUrl$path'),
        headers: {'Authorization': 'Bearer $_accessToken'},
      );
    }
    return res;
  }

  Future<http.Response> _authorizedPost(String path, Map<String, dynamic> body) async {
    if (!isAuthenticated) throw Exception('Not authenticated');
    var res = await _http.post(
      Uri.parse('$_serverUrl$path'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $_accessToken',
      },
      body: jsonEncode(body),
    );
    if (res.statusCode == 401 && await _refreshSession()) {
      res = await _http.post(
        Uri.parse('$_serverUrl$path'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $_accessToken',
        },
        body: jsonEncode(body),
      );
    }
    return res;
  }

  Future<SyncPullResult> pullDelta() async {
    final res = await _authorizedGet('/api/sync?since=$_lastSeq');
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Sync fehlgeschlagen'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final seq = (data['serverSeq'] as num).toInt();

    final folders = (data['folders'] as List).map((raw) {
      final m = raw as Map<String, dynamic>;
      return FolderModel(
        id: m['id'] as String,
        ownerId: m['ownerId'] as String,
        parentId: m['parentId'] as String?,
        name: m['name'] as String,
        icon: (m['icon'] as String?) ?? 'folder',
        color: m['color'] as String?,
        sortOrder: (m['sortOrder'] as num?)?.toInt() ?? 0,
        updatedAt: (m['updatedAt'] as num).toInt(),
        deletedAt: (m['deletedAt'] as num?)?.toInt(),
        version: (m['version'] as num?)?.toInt() ?? 0,
        permission: (m['permission'] as String?) ?? 'owner',
        dirty: false,
      );
    }).toList();

    final notes = (data['notes'] as List).map((raw) {
      final m = raw as Map<String, dynamic>;
      return NoteModel(
        id: m['id'] as String,
        ownerId: m['ownerId'] as String,
        folderId: m['folderId'] as String?,
        title: (m['title'] as String?) ?? '',
        contentJson: m['contentJson'] as String,
        plainText: (m['plainText'] as String?) ?? '',
        tags: ((m['tags'] as List?) ?? const []).map((e) => e.toString()).toList(),
        isPinned: m['isPinned'] == true,
        createdAt: (m['createdAt'] as num).toInt(),
        updatedAt: (m['updatedAt'] as num).toInt(),
        deletedAt: (m['deletedAt'] as num?)?.toInt(),
        version: (m['version'] as num?)?.toInt() ?? 0,
        permission: (m['permission'] as String?) ?? 'owner',
        dirty: false,
      );
    }).toList();

    final folderShares = (data['folderShares'] as List).map((raw) {
      final m = raw as Map<String, dynamic>;
      return ShareEntry(
        targetId: m['folderId'] as String,
        userId: m['userId'] as String,
        username: m['username'] as String,
        displayName: m['displayName'] as String,
        permission: m['permission'] as String,
      );
    }).toList();

    final noteShares = (data['noteShares'] as List).map((raw) {
      final m = raw as Map<String, dynamic>;
      return ShareEntry(
        targetId: m['noteId'] as String,
        userId: m['userId'] as String,
        username: m['username'] as String,
        displayName: m['displayName'] as String,
        permission: m['permission'] as String,
      );
    }).toList();

    await _saveLastSeq(seq);
    return SyncPullResult(
      serverSeq: seq,
      folders: folders,
      notes: notes,
      folderShares: folderShares,
      noteShares: noteShares,
    );
  }

  Future<Map<String, dynamic>> pushDirty({
    required List<FolderModel> folders,
    required List<NoteModel> notes,
  }) async {
    final res = await _authorizedPost('/api/sync/push', {
      'folders': folders
          .map((f) => {
                'id': f.id,
                'parentId': f.parentId,
                'name': f.name,
                'icon': f.icon,
                'color': f.color,
                'sortOrder': f.sortOrder,
                'updatedAt': f.updatedAt,
                'deletedAt': f.deletedAt,
              })
          .toList(),
      'notes': notes
          .map((n) => {
                'id': n.id,
                'folderId': n.folderId,
                'title': n.title,
                'contentJson': n.contentJson,
                'plainText': n.plainText,
                'tags': n.tags,
                'isPinned': n.isPinned,
                'createdAt': n.createdAt,
                'updatedAt': n.updatedAt,
                'deletedAt': n.deletedAt,
              })
          .toList(),
    });
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Push fehlgeschlagen'));
    }
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  Future<List<UserAccount>> fetchUsers() async {
    final res = await _authorizedGet('/api/users');
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Benutzerliste konnte nicht geladen werden'));
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return (data['users'] as List)
        .map((u) => UserAccount.fromJson(u as Map<String, dynamic>))
        .toList();
  }

  Future<void> shareFolder(String folderId, String targetUserId, String permission) async {
    final res = await _authorizedPost('/api/shares/folder', {
      'folderId': folderId,
      'targetUserId': targetUserId,
      'permission': permission,
    });
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Ordner teilen fehlgeschlagen'));
    }
  }

  Future<void> unshareFolder(String folderId, String targetUserId) async {
    final res = await _authorizedPost('/api/shares/folder/remove', {
      'folderId': folderId,
      'targetUserId': targetUserId,
    });
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Freigabe entfernen fehlgeschlagen'));
    }
  }

  Future<void> shareNote(String noteId, String targetUserId, String permission) async {
    final res = await _authorizedPost('/api/shares/note', {
      'noteId': noteId,
      'targetUserId': targetUserId,
      'permission': permission,
    });
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Notiz teilen fehlgeschlagen'));
    }
  }

  Future<void> unshareNote(String noteId, String targetUserId) async {
    final res = await _authorizedPost('/api/shares/note/remove', {
      'noteId': noteId,
      'targetUserId': targetUserId,
    });
    if (res.statusCode != 200) {
      throw Exception(_extractError(res.body, 'Freigabe entfernen fehlgeschlagen'));
    }
  }

  Future<String?> uploadImage(File file, {String? noteId}) async {
    if (!isAuthenticated) return null;
    final uri = Uri.parse('$_serverUrl/api/media/upload');
    final request = http.MultipartRequest('POST', uri)
      ..headers['Authorization'] = 'Bearer $_accessToken';
    if (noteId != null) {
      request.fields['noteId'] = noteId;
    }
    request.files.add(await http.MultipartFile.fromPath('file', file.path));

    final streamed = await request.send();
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode == 401 && await _refreshSession()) {
      return uploadImage(file, noteId: noteId);
    }
    if (streamed.statusCode != 201) {
      throw Exception(_extractError(body, 'Bild-Upload fehlgeschlagen'));
    }
    final data = jsonDecode(body) as Map<String, dynamic>;
    return data['id'] as String;
  }

  Future<File?> downloadMediaToFile(String mediaId, {String extension = 'webp'}) async {
    final cacheDir = await _mediaCacheDir();
    final cachedFile = File(p.join(cacheDir.path, '$mediaId.$extension'));
    if (await cachedFile.exists()) {
      return cachedFile;
    }
    if (!isAuthenticated) return null;
    final res = await _authorizedGet('/api/media/$mediaId');
    if (res.statusCode != 200) return null;
    await cachedFile.writeAsBytes(res.bodyBytes);
    return cachedFile;
  }

  Future<Uint8List?> fetchMediaBytes(String mediaId) async {
    final file = await downloadMediaToFile(mediaId, extension: 'webp');
    if (file == null) return null;
    return file.readAsBytes();
  }

  Future<Directory> _mediaCacheDir() async {
    final dir = await getApplicationSupportDirectory();
    final mediaDir = Directory(p.join(dir.path, 'media_cache'));
    if (!await mediaDir.exists()) {
      await mediaDir.create(recursive: true);
    }
    return mediaDir;
  }

  void connectWebSocket() {
    if (!isAuthenticated) return;
    disconnectWebSocket();
    try {
      final wsBase = _serverUrl!
          .replaceFirst('https://', 'wss://')
          .replaceFirst('http://', 'ws://');
      final channel = WebSocketChannel.connect(Uri.parse('$wsBase/ws'));
      _wsChannel = channel;

      // Authenticate via first message (never URL query parameters)
      channel.sink.add(jsonEncode({'type': 'auth', 'token': _accessToken}));

      _wsSub = channel.stream.listen(
        (event) {
          try {
            final msg = jsonDecode(event.toString()) as Map<String, dynamic>;
            if (msg['type'] == 'auth_ok') {
              onConnectionStateChanged?.call(SyncConnectionState.connected);
            } else if (msg['type'] == 'sync_needed') {
              final seq = (msg['seq'] as num?)?.toInt() ?? 0;
              onRemoteChange?.call(seq);
            }
          } catch (_) {}
        },
        onError: (_) => _scheduleReconnect(),
        onDone: () => _scheduleReconnect(),
      );
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    onConnectionStateChanged?.call(SyncConnectionState.offline);
    _reconnectTimer?.cancel();
    if (!isAuthenticated) return;
    _reconnectTimer = Timer(const Duration(seconds: 6), () {
      if (isAuthenticated) connectWebSocket();
    });
  }

  void disconnectWebSocket() {
    _reconnectTimer?.cancel();
    _wsSub?.cancel();
    _wsSub = null;
    _wsChannel?.sink.close();
    _wsChannel = null;
  }

  Future<void> _saveLastSeq(int seq) async {
    _lastSeq = seq;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kLastSeq, seq);
  }

  String _extractError(String body, String fallback) {
    try {
      final map = jsonDecode(body);
      if (map is Map<String, dynamic> && map['error'] is String) {
        return map['error'] as String;
      }
    } catch (_) {}
    return fallback;
  }

  void dispose() {
    disconnectWebSocket();
    _http.close();
  }
}
