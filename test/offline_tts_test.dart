import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jinggeyuedu/data/services/offline_tts_service.dart';

void main() {
  test('离线包解压：写出模型文件并跳过 rule.far', () async {
    final archive = Archive()
      ..add(ArchiveFile.string('m/model.onnx', 'onnx-bytes'))
      ..add(ArchiveFile.string('m/tokens.txt', 'tokens'))
      ..add(ArchiveFile.string('m/lexicon.txt', 'lexicon'))
      ..add(ArchiveFile.bytes('m/rule.far', Uint8List(2048)));
    final tarBytes = TarEncoder().encode(archive);
    final bz2Bytes = BZip2Encoder().encodeBytes(tarBytes);
    final temp = await Directory.systemTemp.createTemp('jingge_tts_extract');
    try {
      final archiveFile = File('${temp.path}/model.tar.bz2');
      await archiveFile.writeAsBytes(bz2Bytes);
      final out = Directory('${temp.path}/out')..createSync();
      await OfflineTtsEngine.extractArchive(archiveFile, out.path);
      expect(File('${out.path}/model.onnx').existsSync(), isTrue);
      expect(File('${out.path}/tokens.txt').readAsStringSync(), 'tokens');
      expect(File('${out.path}/lexicon.txt').readAsStringSync(), 'lexicon');
      expect(File('${out.path}/rule.far').existsSync(), isFalse);
    } finally {
      await temp.delete(recursive: true);
    }
  });

  test('WAV 头与采样数据正确', () {
    final samples = Float32List.fromList(<double>[0, 0.5, -0.5]);
    final wav = OfflineTtsEngine.buildWavBytes(samples, 22050);
    final data = ByteData.sublistView(wav);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
    expect(data.getUint16(22, Endian.little), 1);
    expect(data.getUint32(24, Endian.little), 22050);
    expect(data.getUint16(34, Endian.little), 16);
    expect(data.getUint32(40, Endian.little), samples.length * 2);
    expect(wav.length, 44 + samples.length * 2);
    expect(data.getInt16(44, Endian.little), 0);
    expect(data.getInt16(46, Endian.little), (0.5 * 32767).round());
    expect(data.getInt16(48, Endian.little), (-0.5 * 32767).round());
  });
}
