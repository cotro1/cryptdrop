import 'dart:io';

import 'package:flutter/services.dart';

/// 把已校验的临时文件发布到用户可见位置；返回可展示路径，失败/不可用返回 null。
typedef CdDownloadsPublisher = Future<String?> Function({
  required String sourcePath,
  required String displayName,
});

/// 平台相关的用户可见文件发布（目前仅 Android：写入公共「下载/CryptDrop/」目录）。
///
/// 其它平台或原生通道不可用（例如单元测试）时返回 null，由调用方回退到应用目录。
class CdPlatformStorage {
  static const MethodChannel _channel = MethodChannel('com.cryptsend.cryptdrop/storage');

  /// 把已通过 SHA-256 校验的临时文件 [sourcePath] 以 [displayName] 发布到系统下载目录，
  /// 返回可展示给用户的路径（如「下载/CryptDrop/photo.jpg」）；失败返回 null。
  static Future<String?> publishToDownloads({
    required String sourcePath,
    required String displayName,
  }) async {
    if (!Platform.isAndroid) return null;
    try {
      final res = await _channel.invokeMethod<String>('publishToDownloads', {
        'sourcePath': sourcePath,
        'displayName': displayName,
      });
      if (res != null && res.isNotEmpty) return res;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
    return null;
  }
}
