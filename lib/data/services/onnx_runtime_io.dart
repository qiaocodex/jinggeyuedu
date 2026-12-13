import 'dart:ffi';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Windows 系统目录中可能存在旧版 onnxruntime.dll，它会被优先加载，
/// 导致模型报 "version not supported" 并崩溃。这里先按绝对路径加载
/// 应用自带的 onnxruntime.dll，后续 sherpa-onnx 会复用已加载的模块。
void preloadOnnxRuntime() {
  if (!Platform.isWindows) return;
  try {
    final dir = File(Platform.resolvedExecutable).parent.path;
    DynamicLibrary.open(p.join(dir, 'onnxruntime.dll'));
  } catch (_) {
    // 加载失败时交给 sherpa-onnx 自行处理。
  }
}
