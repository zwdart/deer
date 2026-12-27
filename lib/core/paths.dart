import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const appFolderName = 'xin.dart.deer';
const legacyFolderName = 'xin.dart.zchat';

class AppPaths {
  late String dataDir;
  late String downloadDir;
  late String picturesDir;
  late String cacheDir;
  late String imagesCacheDir;
  late String transfersCacheDir;

  /// 系统临时缓存目录（仅移动端记录）。用于识别文件选择器复制到缓存的副本，
  /// 避免把用户原始文件误当成缓存文件搬走。
  String tempDir = '';
  String shareDir = '';
  String uploadDir = '';

  String get settingsPath => p.join(dataDir, 'settings.json');
  String get statePath => p.join(dataDir, 'state.json');
  String get databasePath => p.join(dataDir, 'deer.db');
  String get rssDatabasePath => p.join(dataDir, 'deer_rss.db');
  String get rssSettingsPath => p.join(dataDir, 'rss_settings.json');
  String get qrStylePath => p.join(dataDir, 'qr_style.json');
  String get notesPath => p.join(dataDir, 'notes.db');
  String get fontsDir => p.join(dataDir, 'fonts');
  String get rssBackupDir => p.join(dataDir, 'rss_backups');
  /// 收藏/离线源图片。放在应用支持目录而不是系统临时目录，避免被系统清理。
  String get rssOfflineImagesDir => p.join(dataDir, 'rss_offline_images');
  String get rssExportDir => p.join(downloadDir, 'rss');
  String get notesExportDir => p.join(downloadDir, 'notes');
  String get transfersPath => p.join(dataDir, 'transfers-tcp.json');
  String get httpTransfersPath => p.join(dataDir, 'transfers.json');
  String get nearbyFilesDir => p.join(dataDir, 'nearby_files');
  String get nearbySharedDir => p.join(dataDir, 'nearby_shared');

  Future<void> init() async {
    final support = await getApplicationSupportDirectory();
    dataDir = support.path;
    await Directory(dataDir).create(recursive: true);

    Directory? downloads;
    try {
      downloads = await getDownloadsDirectory();
    } catch (_) {}
    downloads ??= await getApplicationDocumentsDirectory();
    downloadDir = p.join(downloads.path, appFolderName);

    Directory? pictures;
    try {
      pictures = await getExternalStorageDirectory();
    } catch (_) {}
    pictures ??= await getApplicationDocumentsDirectory();
    final publicPictures = Directory(p.join(pictures.path, 'Pictures'));
    if (await publicPictures.exists()) {
      picturesDir = p.join(publicPictures.path, appFolderName);
    } else {
      picturesDir = p.join(downloadDir, 'Screenshots');
    }

    cacheDir = p.join(dataDir, 'cache');
    imagesCacheDir = p.join(cacheDir, 'images');
    transfersCacheDir = p.join(cacheDir, 'transfers');
    if (Platform.isAndroid || Platform.isIOS) {
      try {
        tempDir = (await getTemporaryDirectory()).path;
      } catch (_) {}
    }
    await Directory(downloadDir).create(recursive: true);
    await Directory(imagesCacheDir).create(recursive: true);
    await Directory(transfersCacheDir).create(recursive: true);
  }

  void applySettingsDirs(String share, String upload) {
    shareDir = share;
    uploadDir = upload;
  }

  String defaultServerUploadDir() =>
      uploadDir.isNotEmpty ? uploadDir : p.join(dataDir, 'uploads');
}
