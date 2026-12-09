class UserProfile {
  const UserProfile({
    required this.nickname,
    required this.avatar,
    required this.slogan,
    required this.createdAt,
    required this.updatedAt,
  });

  final String nickname;
  final String avatar;
  final String slogan;
  final DateTime createdAt;
  final DateTime updatedAt;

  factory UserProfile.defaults() {
    final now = DateTime.now();
    return UserProfile(
      nickname: '静阁书友',
      avatar: '静',
      slogan: '静心阅读，智慧随行',
      createdAt: now,
      updatedAt: now,
    );
  }

  UserProfile copyWith({
    String? nickname,
    String? avatar,
    String? slogan,
    DateTime? updatedAt,
  }) {
    return UserProfile(
      nickname: nickname ?? this.nickname,
      avatar: avatar ?? this.avatar,
      slogan: slogan ?? this.slogan,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'nickname': nickname,
      'avatar': avatar,
      'slogan': slogan,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      nickname: json['nickname'] as String? ?? '静阁书友',
      avatar: json['avatar'] as String? ?? '静',
      slogan: json['slogan'] as String? ?? '静心阅读，智慧随行',
      createdAt: _date(json['createdAt']),
      updatedAt: _date(json['updatedAt']),
    );
  }

  static DateTime _date(dynamic value) {
    if (value is String) {
      return DateTime.tryParse(value) ?? DateTime.now();
    }
    return DateTime.now();
  }
}
