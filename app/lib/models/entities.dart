class UserAccount {
  final String id;
  final String username;
  final String displayName;
  final String role;

  const UserAccount({
    required this.id,
    required this.username,
    required this.displayName,
    this.role = 'user',
  });

  factory UserAccount.fromJson(Map<String, dynamic> json) {
    return UserAccount(
      id: json['id'] as String,
      username: json['username'] as String,
      displayName: (json['displayName'] ?? json['display_name'] ?? '') as String,
      role: (json['role'] as String?) ?? 'user',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'username': username,
        'displayName': displayName,
        'role': role,
      };
}

class FolderModel {
  final String id;
  final String ownerId;
  final String? parentId;
  final String name;
  final String icon;
  final String? color;
  final int sortOrder;
  final int updatedAt;
  final int? deletedAt;
  final int version;
  final String permission; // 'owner' | 'read' | 'write'
  final bool dirty;

  const FolderModel({
    required this.id,
    required this.ownerId,
    this.parentId,
    required this.name,
    this.icon = 'folder',
    this.color,
    this.sortOrder = 0,
    required this.updatedAt,
    this.deletedAt,
    this.version = 0,
    this.permission = 'owner',
    this.dirty = false,
  });

  bool get isSharedWithMe => permission != 'owner';
  bool get canWrite => permission == 'owner' || permission == 'write';

  FolderModel copyWith({
    String? name,
    String? icon,
    String? color,
    int? sortOrder,
    int? updatedAt,
    int? deletedAt,
    bool clearDeletedAt = false,
    int? version,
    String? permission,
    bool? dirty,
  }) {
    return FolderModel(
      id: id,
      ownerId: ownerId,
      parentId: parentId,
      name: name ?? this.name,
      icon: icon ?? this.icon,
      color: color ?? this.color,
      sortOrder: sortOrder ?? this.sortOrder,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      version: version ?? this.version,
      permission: permission ?? this.permission,
      dirty: dirty ?? this.dirty,
    );
  }
}

class NoteModel {
  final String id;
  final String ownerId;
  final String? folderId;
  final String title;
  final String contentJson;
  final String plainText;
  final List<String> tags;
  final bool isPinned;
  final int sortOrder;
  final int createdAt;
  final int updatedAt;
  final int? deletedAt;
  final int version;
  final String permission; // 'owner' | 'read' | 'write'
  final bool dirty;

  const NoteModel({
    required this.id,
    required this.ownerId,
    this.folderId,
    required this.title,
    required this.contentJson,
    this.plainText = '',
    this.tags = const [],
    this.isPinned = false,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
    this.version = 0,
    this.permission = 'owner',
    this.dirty = false,
  });

  bool get isSharedWithMe => permission != 'owner';
  bool get canWrite => permission == 'owner' || permission == 'write';
  bool get isTrashed => deletedAt != null;

  NoteModel copyWith({
    String? folderId,
    bool clearFolderId = false,
    String? title,
    String? contentJson,
    String? plainText,
    List<String>? tags,
    bool? isPinned,
    int? sortOrder,
    int? updatedAt,
    int? deletedAt,
    bool clearDeletedAt = false,
    int? version,
    String? permission,
    bool? dirty,
  }) {
    return NoteModel(
      id: id,
      ownerId: ownerId,
      folderId: clearFolderId ? null : (folderId ?? this.folderId),
      title: title ?? this.title,
      contentJson: contentJson ?? this.contentJson,
      plainText: plainText ?? this.plainText,
      tags: tags ?? this.tags,
      isPinned: isPinned ?? this.isPinned,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
      version: version ?? this.version,
      permission: permission ?? this.permission,
      dirty: dirty ?? this.dirty,
    );
  }
}

class ShareEntry {
  final String targetId; // folderId or noteId
  final String userId;
  final String username;
  final String displayName;
  final String permission; // 'read' | 'write'

  const ShareEntry({
    required this.targetId,
    required this.userId,
    required this.username,
    required this.displayName,
    required this.permission,
  });
}

enum SyncConnectionState {
  offline,
  syncing,
  connected,
  error,
}
