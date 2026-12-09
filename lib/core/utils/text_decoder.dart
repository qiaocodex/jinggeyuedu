import 'dart:convert';
import 'dart:typed_data';

import 'package:fast_gbk/fast_gbk.dart';

/// 解码本地文本文件。优先 UTF-8，失败后回退 GBK，最后做宽容解码。
String decodeTextBytes(Uint8List bytes) {
  var data = bytes;
  if (data.length >= 3 &&
      data[0] == 0xEF &&
      data[1] == 0xBB &&
      data[2] == 0xBF) {
    data = data.sublist(3);
  }
  String text;
  try {
    text = utf8.decode(data);
  } on FormatException {
    try {
      text = gbk.decode(data);
    } catch (_) {
      text = utf8.decode(data, allowMalformed: true);
    }
  }
  return normalizeText(text);
}

String normalizeText(String input) {
  return input
      .replaceAll('\uFEFF', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .replaceAll('\u0000', '');
}
