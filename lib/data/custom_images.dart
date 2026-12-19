/// 背景图与个人页头图的本地文件：选图、复制进 App 私有目录、取色与删除。
///
/// 两类图片都只存在本机（`appDataDir()/custom/...`），不上传、不写回知乎。
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:image_picker/image_picker.dart';

import '../app_dirs.dart';
import 'monet_color.dart';

/// App 私有目录里放自定义图片的子目录名。
const String _customFolder = 'custom';

/// 图片当前是否真的在本机存在（设置里可能残留已被系统清掉的文件路径）。
bool storedImageExists(String path) =>
    path.isNotEmpty && File(path).existsSync();

/// 把选中的图片复制进 App 私有目录，返回新路径；用户取消选图返回 null。
///
/// [category] 是子目录（`background` / `profile`），[name] 是文件名前缀；
/// 文件名带时间戳，换图后路径一定变，图片缓存不会继续显示旧图。
/// [maxWidth] 交给 image_picker 在选图时先缩到合理尺寸，避免把几千万像素的
/// 原图整张读进内存。
Future<String?> pickAndStoreImage({
  required String category,
  required String name,
  double maxWidth = 2000,
}) async {
  final picked = await ImagePicker().pickImage(
    source: ImageSource.gallery,
    maxWidth: maxWidth,
  );
  if (picked == null) return null;
  final root = await appDataDir();
  final folder = Directory(
    '${root.path}${Platform.pathSeparator}$_customFolder'
    '${Platform.pathSeparator}$category',
  );
  await folder.create(recursive: true);
  final target = File(
    '${folder.path}${Platform.pathSeparator}$name'
    '_${DateTime.now().microsecondsSinceEpoch}${_extensionOf(picked.path)}',
  );
  await File(picked.path).copy(target.path);
  return target.path;
}

/// 删除一张由 [pickAndStoreImage] 存进来的图；目录外的路径一律不碰。
Future<void> deleteStoredImage(String path) async {
  if (path.isEmpty) return;
  try {
    final root = await appDataDir();
    final marker =
        '${Platform.pathSeparator}$_customFolder${Platform.pathSeparator}';
    if (!path.startsWith('${root.path}${Platform.pathSeparator}') ||
        !path.contains(marker)) {
      return;
    }
    final file = File(path);
    if (await file.exists()) await file.delete();
  } on Object {
    // 删除失败（文件已被系统清理等）不影响设置本身，静默即可。
  }
}

/// 从小图里读出主色种子。解码时缩到 64px 宽，色彩统计足够、内存也不大。
///
/// 图片损坏、不是有效图片或取不到像素时返回 0。
Future<int> extractMonetSeedFromFile(String path) async {
  if (!storedImageExists(path)) return 0;
  try {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 64);
    final ui.FrameInfo frame;
    try {
      frame = await codec.getNextFrame();
    } finally {
      codec.dispose();
    }
    final image = frame.image;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return 0;
      final raw = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final pixels = <int>[];
      for (var i = 0; i + 3 < raw.length; i += 4) {
        if (raw[i + 3] < 128) continue;
        pixels.add(
          0xFF000000 | (raw[i] << 16) | (raw[i + 1] << 8) | raw[i + 2],
        );
      }
      return monetSeedArgbFromPixels(pixels);
    } finally {
      image.dispose();
    }
  } on Object {
    return 0;
  }
}

String _extensionOf(String path) {
  final name = path.split(Platform.pathSeparator).last;
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) return '.jpg';
  final ext = name.substring(dot + 1).toLowerCase();
  return switch (ext) {
    'jpg' || 'jpeg' || 'png' || 'webp' || 'gif' || 'bmp' || 'heic' => '.$ext',
    _ => '.jpg',
  };
}
