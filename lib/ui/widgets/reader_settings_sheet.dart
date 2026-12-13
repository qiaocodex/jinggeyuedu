import 'package:material_ui/material_ui.dart';

import '../../core/reader_palette.dart';
import '../../data/models/reader_settings.dart';

Future<void> showReaderSettingsSheet(
  BuildContext context, {
  required ReaderSettings settings,
  required ValueChanged<ReaderSettings> onChange,
  bool showPreview = true,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return _ReaderSettingsSheet(
        initial: settings,
        onChange: onChange,
        showPreview: showPreview,
      );
    },
  );
}

class _ReaderSettingsSheet extends StatefulWidget {
  const _ReaderSettingsSheet({
    required this.initial,
    required this.onChange,
    required this.showPreview,
  });

  final ReaderSettings initial;
  final ValueChanged<ReaderSettings> onChange;
  final bool showPreview;

  @override
  State<_ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends State<_ReaderSettingsSheet> {
  late ReaderSettings _settings;

  @override
  void initState() {
    super.initState();
    _settings = widget.initial;
  }

  void _update(ReaderSettings next) {
    setState(() => _settings = next);
    widget.onChange(next);
  }

  @override
  Widget build(BuildContext context) {
    final palette = paletteFor(_settings.theme);
    final fallback = fontFallbackFor(_settings.font);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        border: Border(top: BorderSide(color: palette.divider)),
      ),
      padding: EdgeInsets.fromLTRB(20, 10, 20, 18 + bottomInset),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.divider,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Text(
                    '阅读设置',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: palette.text,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '自动保存',
                    style: TextStyle(
                      fontSize: 11,
                      color: palette.secondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _Label('阅读方式', palette),
              const SizedBox(height: 10),
              Row(
                children: ReaderLayout.values.map((layout) {
                  final selected = _settings.layout == layout;
                  return Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: ChoiceChip(
                      label: Text(layout.label),
                      selected: selected,
                      onSelected: (_) =>
                          _update(_settings.copyWith(layout: layout)),
                      selectedColor: palette.accent.withValues(alpha: 0.16),
                      backgroundColor: palette.background,
                      side: BorderSide(
                        color: selected ? palette.accent : palette.divider,
                      ),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        color: selected ? palette.accent : palette.secondary,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400,
                      ),
                      showCheckmark: false,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 6),
              Text(
                _settings.layout.hint,
                style: TextStyle(fontSize: 11, color: palette.secondary),
              ),
              if (_settings.layout == ReaderLayout.page) ...[
                const SizedBox(height: 14),
                _Label('翻页效果', palette),
                const SizedBox(height: 10),
                Row(
                  children: PageTurnEffect.values.map((effect) {
                    final selected = _settings.pageTurn == effect;
                    return Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: ChoiceChip(
                        label: Text(effect.label),
                        selected: selected,
                        onSelected: (_) =>
                            _update(_settings.copyWith(pageTurn: effect)),
                        selectedColor: palette.accent.withValues(alpha: 0.16),
                        backgroundColor: palette.background,
                        side: BorderSide(
                          color: selected ? palette.accent : palette.divider,
                        ),
                        labelStyle: TextStyle(
                          fontSize: 12,
                          color: selected ? palette.accent : palette.secondary,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w400,
                        ),
                        showCheckmark: false,
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 6),
                Text(
                  _settings.pageTurn.hint,
                  style: TextStyle(fontSize: 11, color: palette.secondary),
                ),
              ],
              const SizedBox(height: 14),
              if (widget.showPreview) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  decoration: BoxDecoration(
                    color: palette.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: palette.divider),
                  ),
                  child: Text(
                    '静心阅读，智慧随行。此刻的字号与行距，会实时应用到正在阅读的章节。',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: _settings.fontSize,
                      height: _settings.lineHeight,
                      color: palette.text,
                      fontFamilyFallback: fallback,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
              ],
              _Label('阅读主题', palette),
              const SizedBox(height: 10),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: ReaderTheme.values.map((theme) {
                  final itemPalette = paletteFor(theme);
                  final selected = _settings.theme == theme;
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _update(_settings.copyWith(theme: theme)),
                    child: Container(
                      width: 74,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: itemPalette.background,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: selected ? palette.accent : palette.divider,
                          width: selected ? 2 : 1,
                        ),
                      ),
                      child: Column(
                        children: [
                          Text(
                            '文',
                            style: TextStyle(
                              fontSize: 17,
                              color: itemPalette.text,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            theme.label,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: itemPalette.secondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  _Label('字号', palette),
                  const Spacer(),
                  Text(
                    _settings.fontSize.toStringAsFixed(0),
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.secondary,
                    ),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: palette.accent,
                  inactiveTrackColor: palette.divider,
                  thumbColor: palette.accent,
                  overlayColor: palette.accent.withValues(alpha: 0.12),
                  trackHeight: 2.5,
                ),
                child: Slider(
                  min: 15,
                  max: 30,
                  divisions: 15,
                  value: _settings.fontSize.clamp(15, 30),
                  onChanged: (value) => _update(
                    _settings.copyWith(fontSize: value),
                  ),
                ),
              ),
              Row(
                children: [
                  _Label('行距', palette),
                  const Spacer(),
                  Text(
                    _settings.lineHeight.toStringAsFixed(2),
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.secondary,
                    ),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: palette.accent,
                  inactiveTrackColor: palette.divider,
                  thumbColor: palette.accent,
                  overlayColor: palette.accent.withValues(alpha: 0.12),
                  trackHeight: 2.5,
                ),
                child: Slider(
                  min: 1.4,
                  max: 2.2,
                  divisions: 16,
                  value: _settings.lineHeight.clamp(1.4, 2.2),
                  onChanged: (value) => _update(
                    _settings.copyWith(lineHeight: value),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              _Label('字体', palette),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: ReaderFont.values.map((font) {
                  final selected = _settings.font == font;
                  return ChoiceChip(
                    label: Text(font.label),
                    selected: selected,
                    onSelected: (_) =>
                        _update(_settings.copyWith(font: font)),
                    selectedColor: palette.accent.withValues(alpha: 0.16),
                    backgroundColor: palette.background,
                    side: BorderSide(
                      color: selected ? palette.accent : palette.divider,
                    ),
                    labelStyle: TextStyle(
                      fontSize: 12,
                      color: selected ? palette.accent : palette.secondary,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                    showCheckmark: false,
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  _Label('段首缩进', palette),
                  const Spacer(),
                  Switch(
                    value: _settings.indentFirstLine,
                    activeThumbColor: palette.accent,
                    onChanged: (value) => _update(
                      _settings.copyWith(indentFirstLine: value),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, this.palette);

  final String text;
  final ReaderPalette palette;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: palette.text,
      ),
    );
  }
}
