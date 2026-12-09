/// WebDAV（坚果云等）账号配置。密码使用坚果云「应用密码」，
/// 仅保存在本机 Hive 中，不做任何上传。
class WebDavAccount {
  const WebDavAccount({
    required this.baseUrl,
    required this.username,
    required this.password,
    this.rootPath = '',
  });

  final String baseUrl;
  final String username;
  final String password;

  /// 初始打开的目录（可为空，表示服务根目录）。
  final String rootPath;

  static const WebDavAccount empty = WebDavAccount(
    baseUrl: '',
    username: '',
    password: '',
  );

  bool get configured =>
      baseUrl.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.isNotEmpty;

  /// 保证以 `/` 结尾，便于按相对路径解析。
  String get normalizedBaseUrl {
    final trimmed = baseUrl.trim();
    if (trimmed.isEmpty) return trimmed;
    return trimmed.endsWith('/') ? trimmed : '$trimmed/';
  }

  String get host {
    final uri = Uri.tryParse(normalizedBaseUrl);
    if (uri == null || uri.host.isEmpty) return baseUrl.trim();
    return '${uri.scheme}://${uri.host}';
  }

  WebDavAccount copyWith({
    String? baseUrl,
    String? username,
    String? password,
    String? rootPath,
  }) {
    return WebDavAccount(
      baseUrl: baseUrl ?? this.baseUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      rootPath: rootPath ?? this.rootPath,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'baseUrl': baseUrl,
      'username': username,
      'password': password,
      'rootPath': rootPath,
    };
  }

  factory WebDavAccount.fromJson(Map<String, dynamic> json) {
    return WebDavAccount(
      baseUrl: json['baseUrl'] as String? ?? '',
      username: json['username'] as String? ?? '',
      password: json['password'] as String? ?? '',
      rootPath: json['rootPath'] as String? ?? '',
    );
  }

  @override
  bool operator ==(Object other) {
    return other is WebDavAccount &&
        other.baseUrl == baseUrl &&
        other.username == username &&
        other.password == password &&
        other.rootPath == rootPath;
  }

  @override
  int get hashCode => Object.hash(baseUrl, username, password, rootPath);
}
