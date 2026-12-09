import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../data/models/book.dart';
import '../../state/app_state.dart';

const List<List<Color>> _coverPalettes = [
  [Color(0xFF3E6B58), Color(0xFF24463A)],
  [Color(0xFF4C5C7A), Color(0xFF2C3750)],
  [Color(0xFF9A5F45), Color(0xFF6C3D2A)],
  [Color(0xFF6D4C73), Color(0xFF432E4A)],
  [Color(0xFF38706E), Color(0xFF204846)],
  [Color(0xFF7A6440), Color(0xFF50402A)],
];

class BookCover extends StatelessWidget {
  const BookCover({
    super.key,
    required this.book,
    required this.width,
    required this.height,
  });

  final Book book;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = _coverPalettes[book.coverSeed % _coverPalettes.length];
    final compact = width < 72;
    final coverBytes = context.select<AppState, Uint8List?>(
      (state) => state.coverFor(book.id),
    );
    if (coverBytes != null && coverBytes.isNotEmpty) {
      final radius = BorderRadius.circular(compact ? 6 : 10);
      return Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: compact ? 4 : 12,
              offset: Offset(0, compact ? 2 : 5),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Image.memory(
          coverBytes,
          width: width,
          height: height,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) =>
              _buildGeneratedCover(colors, compact),
        ),
      );
    }
    return _buildGeneratedCover(colors, compact);
  }

  Widget _buildGeneratedCover(List<Color> colors, bool compact) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(compact ? 6 : 10),
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: compact ? 4 : 12,
            offset: Offset(0, compact ? 2 : 5),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned(
            right: -width * 0.35,
            top: -width * 0.3,
            child: Container(
              width: width * 0.9,
              height: width * 0.9,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          Positioned(
            left: compact ? 5 : 8,
            top: 0,
            bottom: 0,
            child: Container(
              width: 1.2,
              color: Colors.white.withValues(alpha: 0.22),
            ),
          ),
          if (compact)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  book.title.length > 2
                      ? book.title.substring(0, 2)
                      : book.title,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.92),
                    fontSize: width * 0.24,
                    height: 1.15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '静阁 · ${book.format.label}',
                    style: TextStyle(
                      fontSize: 8.5,
                      letterSpacing: 1.4,
                      color: Colors.white.withValues(alpha: 0.68),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: Text(
                      book.title,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: (width * 0.15).clamp(14, 20).toDouble(),
                        height: 1.3,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Text(
                    book.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9.5,
                      color: Colors.white.withValues(alpha: 0.72),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
