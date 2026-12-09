import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../state/app_state.dart';
import '../actions/book_actions.dart';

/// 监听 [AppState.achievementToasts]，在新成就解锁时弹出 SnackBar 即时提示。
///
/// 需置于 MaterialApp 之下（能解析到根 ScaffoldMessenger），通常放在
/// RootShell 外层。即使在阅读器等被 push 的路由中触发解锁，也能在当前可见
/// 页面顶部弹出提示。
class AchievementToastListener extends StatefulWidget {
  const AchievementToastListener({super.key, required this.child});

  final Widget child;

  @override
  State<AchievementToastListener> createState() =>
      _AchievementToastListenerState();
}

class _AchievementToastListenerState extends State<AchievementToastListener> {
  late AppState _state;

  @override
  void initState() {
    super.initState();
    _state = context.read<AppState>();
    _state.achievementToasts.addListener(_onToastsChanged);
    // 启动时可能已在 load() 阶段入队了提示（如首次运行解锁「初入静阁」），
    // 首帧后主动消费一次，避免漏提示。
    WidgetsBinding.instance.addPostFrameCallback((_) => _drain());
  }

  @override
  void dispose() {
    _state.achievementToasts.removeListener(_onToastsChanged);
    super.dispose();
  }

  void _onToastsChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _drain());
  }

  void _drain() {
    if (!mounted) return;
    final pending = _state.consumeAchievementToasts();
    if (pending.isEmpty) return;
    final names = pending.map((def) => def.title).join('、');
    showAppSnack(context, '🎉 解锁成就：$names');
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
