import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../data/services/book_import_service.dart';
import '../../data/services/sample_library.dart';
import '../../state/app_state.dart';
import '../screens/reader_screen.dart';

Future<void> openReader(BuildContext context, String bookId) {
  return Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ReaderScreen(bookId: bookId),
    ),
  );
}

void showAppSnack(
  BuildContext context,
  String message, {
  SnackBarAction? action,
}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(milliseconds: 2400),
        action: action,
      ),
    );
}

String _friendlyError(Object error) {
  if (error is FormatException) return error.message;
  return error.toString();
}

Future<void> pickAndImportBook(BuildContext context) async {
  final state = context.read<AppState>();
  List<PlatformFile> files;
  try {
    files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: BookImportService.supportedExtensions,
    );
  } catch (error) {
    if (context.mounted) {
      showAppSnack(context, '无法打开文件选择器：${_friendlyError(error)}');
    }
    return;
  }
  if (files.isEmpty) return;
  final file = files.first;
  Uint8List bytes;
  try {
    bytes = await file.readAsBytes();
  } catch (error) {
    if (context.mounted) {
      showAppSnack(context, '无法读取该文件内容：${_friendlyError(error)}');
    }
    return;
  }
  if (!context.mounted) return;

  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2.4),
          ),
          SizedBox(width: 16),
          Expanded(child: Text('正在解析、分章并写入本地书库…')),
        ],
      ),
    ),
  );

  try {
    final book = await state.importBook(bytes: bytes, fileName: file.name);
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    showAppSnack(
      context,
      '《${book.title}》已加入书架，共 ${book.totalChapters} 章',
      action: SnackBarAction(
        label: '开始阅读',
        onPressed: () => openReader(context, book.id),
      ),
    );
  } catch (error) {
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop();
    showAppSnack(context, '导入失败：${_friendlyError(error)}');
  }
}

Future<void> addSampleToShelf(BuildContext context, SampleBook sample) async {
  final state = context.read<AppState>();
  try {
    final book = await state.addSampleBook(sample);
    if (!context.mounted) return;
    showAppSnack(
      context,
      '《${book.title}》已加入书架',
      action: SnackBarAction(
        label: '开始阅读',
        onPressed: () => openReader(context, book.id),
      ),
    );
  } catch (error) {
    if (!context.mounted) return;
    showAppSnack(context, '添加示例书籍失败：${_friendlyError(error)}');
  }
}
