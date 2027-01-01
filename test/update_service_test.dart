import 'dart:convert';
import 'dart:io';

import 'package:deer/services/update/rurss_update_source.dart';
import 'package:deer/services/update/update_models.dart';
import 'package:deer/services/update/update_platform.dart';
import 'package:deer/services/update/update_service.dart';
import 'package:deer/state/update_view_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppVersion', () {
    test('compares semantic versions', () {
      expect(
        AppVersion.parse('1.0.0').compareTo(AppVersion.parse('1.0.1')),
        -1,
      );
      expect(AppVersion.parse('1.2.0').compareTo(AppVersion.parse('1.1.9')), 1);
      expect(
        AppVersion.parse('v1.2.3').compareTo(AppVersion.parse('1.2.3')),
        0,
      );
    });

    test('compares build numbers only when both are present', () {
      expect(
        AppVersion.parse('1.0.0+2').compareTo(AppVersion.parse('1.0.0+1')),
        1,
      );
      expect(
        AppVersion.parse('1.0.0+1').compareTo(AppVersion.parse('1.0.0')),
        0,
      );
    });

    test('handles prereleases', () {
      expect(
        AppVersion.parse('2.0.0-beta').compareTo(AppVersion.parse('2.0.0')),
        -1,
      );
      expect(
        AppVersion.parse('2.0.0-beta.2')
            .compareTo(AppVersion.parse('2.0.0-beta.1')),
        1,
      );
      expect(
        AppVersion.parse('2.0.0-rc.1')
            .compareTo(AppVersion.parse('2.0.0-beta.9')),
        1,
      );
    });
  });

  group('UpdateFeedParser', () {
    test('default release feed points to zouon/deer', () {
      final service = UpdateService();
      expect(
        service.feedUrl,
        'https://api.github.com/repos/zouon/deer/releases/latest',
      );
      expect(
        UpdateService.githubReleases,
        'https://api.github.com/repos/zouon/deer/releases',
      );
    });

    test('parses GitHub release JSON', () {
      final release = UpdateFeedParser.parseRelease({
        'tag_name': 'v1.2.0',
        'name': 'deer 1.2.0',
        'body': 'Fixes and improvements',
        'html_url': 'https://github.com/zouon/deer/releases/tag/v1.2.0',
        'published_at': '2026-01-02T03:04:05Z',
        'prerelease': false,
        'assets': [
          {
            'name': 'deer-linux-x64.tar.gz',
            'browser_download_url': 'https://example.com/deer-linux-x64.tar.gz',
            'size': 1234,
            'content_type': 'application/gzip',
          },
          {'name': 'broken-asset'},
        ],
      });

      expect(release.version, 'v1.2.0');
      expect(release.tagName, 'v1.2.0');
      expect(release.name, 'deer 1.2.0');
      expect(release.notes, 'Fixes and improvements');
      expect(release.publishedAt, DateTime.utc(2026, 1, 2, 3, 4, 5));
      expect(release.assets.length, 1);
      expect(release.assets.first.size, 1234);
      expect(release.assets.first.contentType, 'application/gzip');
    });

    test('parses custom server JSON', () {
      final release = UpdateFeedParser.parseRelease({
        'version': '1.3.0',
        'build': 13,
        'notes': 'Custom feed',
        'release_url': 'https://updates.example.com/deer/1.3.0',
        'assets': [
          {
            'name': 'deer-windows-x64.zip',
            'download_url': 'https://updates.example.com/deer-windows-x64.zip',
            'bytes': 55,
          },
        ],
      });

      expect(release.version, '1.3.0');
      expect(release.build, 13);
      expect(release.htmlUrl, 'https://updates.example.com/deer/1.3.0');
      expect(
        release.assets.first.url,
        'https://updates.example.com/deer-windows-x64.zip',
      );
      expect(release.assets.first.size, 55);
    });

    test('picks the first stable item from a release list', () {
      final release = UpdateFeedParser.parseRelease([
        {'tag_name': 'v2.0.0-beta', 'prerelease': true},
        {'tag_name': 'v1.9.0', 'body': 'stable'},
      ]);
      expect(release.tagName, 'v1.9.0');
    });

    test('rejects invalid release payloads', () {
      expect(
        () => UpdateFeedParser.parseRelease({'name': 'missing version'}),
        throwsA(isA<UpdateException>()),
      );
      expect(
        () => UpdateFeedParser.parseRelease([]),
        throwsA(isA<UpdateException>()),
      );
    });
  });

  group('asset selection', () {
    final assets = [
      const UpdateAsset(name: 'deer-android.apk', url: 'https://x/android.apk'),
      const UpdateAsset(
        name: 'deer-ios-unsigned.zip',
        url: 'https://x/ios.zip',
      ),
      const UpdateAsset(name: 'deer-macos.zip', url: 'https://x/macos.zip'),
      const UpdateAsset(
        name: 'deer-linux-x64.tar.gz',
        url: 'https://x/linux.tar.gz',
      ),
      const UpdateAsset(
        name: 'deer-windows-x64.zip',
        url: 'https://x/windows.zip',
      ),
      const UpdateAsset(
        name: 'deer-linux-x64.tar.gz.sha256',
        url: 'https://x/sha',
      ),
    ];

    test('selects a distinct package for every platform', () {
      expect(
        UpdateService.selectAsset(assets, UpdatePlatform.android)?.name,
        'deer-android.apk',
      );
      expect(
        UpdateService.selectAsset(assets, UpdatePlatform.ios)?.name,
        'deer-ios-unsigned.zip',
      );
      expect(
        UpdateService.selectAsset(assets, UpdatePlatform.macOS)?.name,
        'deer-macos.zip',
      );
      expect(
        UpdateService.selectAsset(assets, UpdatePlatform.windows)?.name,
        'deer-windows-x64.zip',
      );
      expect(
        UpdateService.selectAsset(assets, UpdatePlatform.linux)?.name,
        'deer-linux-x64.tar.gz',
      );
    });

    test('prefers the package format the app was installed with', () {
      const linuxAssets = [
        UpdateAsset(
          name: 'deer-1.2.3-linux-x64-portable.AppImage',
          url: 'https://x/portable.AppImage',
        ),
        UpdateAsset(
          name: 'deer-1.2.3-linux-x64.deb',
          url: 'https://x/deer.deb',
        ),
        UpdateAsset(
          name: 'deer-1.2.3-linux-x64.rpm',
          url: 'https://x/deer.rpm',
        ),
      ];
      // 识别不出安装方式时保持原有默认：AppImage。
      expect(
        UpdateService.selectAsset(linuxAssets, UpdatePlatform.linux)?.name,
        'deer-1.2.3-linux-x64-portable.AppImage',
      );
      // 按当前安装方式优先同格式的包，避免系统里出现两份应用。
      expect(
        UpdateService.selectAsset(
          linuxAssets,
          UpdatePlatform.linux,
          preferredExtension: '.deb',
        )?.name,
        'deer-1.2.3-linux-x64.deb',
      );
      expect(
        UpdateService.selectAsset(
          linuxAssets,
          UpdatePlatform.linux,
          preferredExtension: '.appimage',
        )?.name,
        'deer-1.2.3-linux-x64-portable.AppImage',
      );
      // 发布包里没有对应格式时仍能回退，不会拿不到更新。
      expect(
        UpdateService.selectAsset(
          const [
            UpdateAsset(name: 'deer-linux-x64.AppImage', url: 'https://x/a'),
          ],
          UpdatePlatform.linux,
          preferredExtension: '.deb',
        )?.name,
        'deer-linux-x64.AppImage',
      );
    });

    test('prefers full installer over portable single-file build', () {
      const windowsAssets = [
        UpdateAsset(
          name: 'deer-1.2.3-windows-x64-portable.exe',
          url: 'https://x/portable.exe',
        ),
        UpdateAsset(
          name: 'deer-1.2.3-windows-x64-setup.exe',
          url: 'https://x/setup.exe',
        ),
      ];
      expect(
        UpdateService.selectAsset(
          windowsAssets,
          UpdatePlatform.windows,
          architecture: 'x64',
        )?.name,
        'deer-1.2.3-windows-x64-setup.exe',
      );
    });

    test('uses architecture hints when provided', () {
      const multiArch = [
        UpdateAsset(name: 'deer-arm64.apk', url: 'https://x/arm64.apk'),
        UpdateAsset(name: 'deer-x64.apk', url: 'https://x/x64.apk'),
      ];
      expect(
        UpdateService.selectAsset(
          multiArch,
          UpdatePlatform.android,
          architecture: 'arm64',
        )?.name,
        'deer-arm64.apk',
      );
      expect(
        UpdateService.selectAsset(
          multiArch,
          UpdatePlatform.android,
          architecture: 'x64',
        )?.name,
        'deer-x64.apk',
      );
    });

    test('returns null when no package matches the platform', () {
      const onlyIpa = [
        UpdateAsset(name: 'deer.ipa', url: 'https://x/deer.ipa'),
      ];
      expect(
        UpdateService.selectAsset(onlyIpa, UpdatePlatform.windows),
        isNull,
      );
    });
  });

  group('downloaded package reuse', () {
    final asset = const UpdateAsset(
      name: 'deer-1.1.0-linux-x64.tar.gz',
      url: 'https://example.com/deer-1.1.0-linux-x64.tar.gz',
      size: 12,
    );

    Future<Directory> tempDir() =>
        Directory.systemTemp.createTemp('deer-update-test-');

    UpdateCheckResult makeResult({String version = 'v1.1.0'}) {
      final release = UpdateRelease(
        version: version,
        tagName: version,
        name: 'deer $version',
        notes: '',
        htmlUrl: 'https://example.com',
        assets: [asset],
      );
      return UpdateCheckResult(
        localVersion: AppVersion.parse('1.0.0'),
        remoteVersion: AppVersion.parse(version),
        release: release,
        asset: asset,
        platform: UpdatePlatform.linux,
      );
    }

    test('cache name is stable but differs by version and asset', () {
      final first = UpdateService.cachedFileName('v1.1.0', asset);
      expect(first, UpdateService.cachedFileName('v1.1.0', asset));
      expect(first, isNot(UpdateService.cachedFileName('v1.2.0', asset)));
      expect(
        first,
        isNot(
          UpdateService.cachedFileName(
            'v1.1.0',
            const UpdateAsset(
              name: 'deer-1.1.0-linux-x64.tar.gz',
              url: 'https://mirror.example.com/deer.tar.gz',
              size: 12,
            ),
          ),
        ),
      );
      expect(first.endsWith('.tar.gz'), isTrue);
    });

    test(
      'findCachedDownload accepts complete file and drops partial file',
      () async {
        final dir = await tempDir();
        addTearDown(() => dir.delete(recursive: true));
        final file = File(
          '${dir.path}/${UpdateService.cachedFileName('v1.1.0', asset)}',
        );

        expect(
          await UpdateService.findCachedDownload(
            'v1.1.0',
            asset,
            directory: dir,
          ),
          isNull,
        );

        await file.writeAsBytes(List<int>.filled(12, 7));
        expect(
          (await UpdateService.findCachedDownload(
            'v1.1.0',
            asset,
            directory: dir,
          ))?.path,
          file.path,
        );

        await file.writeAsBytes(List<int>.filled(5, 7));
        expect(
          await UpdateService.findCachedDownload(
            'v1.1.0',
            asset,
            directory: dir,
          ),
          isNull,
        );
        expect(await file.exists(), isFalse);
      },
    );

    test('check reuses cached package and skips download state', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/cached.tar.gz');
      final model = UpdateViewModel(
        service: _FakeUpdateService(makeResult(), file),
        platform: UpdatePlatform.linux,
      );
      addTearDown(model.dispose);

      await model.check(localVersion: '1.0.0');

      expect(model.status, UpdateStatus.downloaded);
      expect(model.downloadedFile, file);
    });

    test('check without cache keeps available state', () async {
      final model = UpdateViewModel(
        service: _FakeUpdateService(makeResult(), null),
        platform: UpdatePlatform.linux,
      );
      addTearDown(model.dispose);

      await model.check(localVersion: '1.0.0');

      expect(model.status, UpdateStatus.available);
      expect(model.downloadedFile, isNull);
    });
  });

  group('分享已下载的安装包', () {
    Future<Directory> tempDir() =>
        Directory.systemTemp.createTemp('deer-update-share-');

    test('平台不支持文件分享时返回降级提示', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/deer.deb')..writeAsBytesSync([1, 2]);
      final asset = const UpdateAsset(
        name: 'deer-linux-x64.deb',
        url: 'https://example.com/deer.deb',
        size: 2,
      );
      final result = UpdateCheckResult(
        localVersion: AppVersion.parse('1.0.0'),
        remoteVersion: AppVersion.parse('v1.1.0'),
        release: UpdateRelease(
          version: 'v1.1.0',
          tagName: 'v1.1.0',
          name: 'deer 1.1.0',
          notes: '',
          htmlUrl: 'https://example.com',
          assets: [asset],
        ),
        asset: asset,
        platform: UpdatePlatform.linux,
      );
      final model = UpdateViewModel(
        service: _FakeUpdateService(result, file, shareOk: false),
        platform: UpdatePlatform.linux,
      );
      addTearDown(model.dispose);
      await model.check(localVersion: '1.0.0');

      expect(await model.shareDownloaded(), 'update.share_unsupported');
    });

    test('能唤起系统分享面板时返回 null', () async {
      final dir = await tempDir();
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/deer.deb')..writeAsBytesSync([1, 2]);
      final asset = const UpdateAsset(
        name: 'deer-linux-x64.deb',
        url: 'https://example.com/deer.deb',
        size: 2,
      );
      final result = UpdateCheckResult(
        localVersion: AppVersion.parse('1.0.0'),
        remoteVersion: AppVersion.parse('v1.1.0'),
        release: UpdateRelease(
          version: 'v1.1.0',
          tagName: 'v1.1.0',
          name: 'deer 1.1.0',
          notes: '',
          htmlUrl: 'https://example.com',
          assets: [asset],
        ),
        asset: asset,
        platform: UpdatePlatform.android,
      );
      final model = UpdateViewModel(
        service: _FakeUpdateService(result, file, shareOk: true),
        platform: UpdatePlatform.android,
      );
      addTearDown(model.dispose);
      await model.check(localVersion: '1.0.0');

      expect(await model.shareDownloaded(), isNull);
    });
  });

  group('桌面端打开安装包后退出当前进程', () {
    Future<(Directory, File, UpdateCheckResult)> setUpWindowsPackage() async {
      final dir = await Directory.systemTemp.createTemp('deer-update-open-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/deer-windows-x64-setup.exe')
        ..writeAsBytesSync([1, 2, 3]);
      const asset = UpdateAsset(
        name: 'deer-windows-x64-setup.exe',
        url: 'https://example.com/deer-windows-x64-setup.exe',
        size: 3,
      );
      final result = UpdateCheckResult(
        localVersion: AppVersion.parse('1.0.0'),
        remoteVersion: AppVersion.parse('v1.1.0'),
        release: UpdateRelease(
          version: 'v1.1.0',
          tagName: 'v1.1.0',
          name: 'deer 1.1.0',
          notes: '',
          htmlUrl: 'https://example.com',
          assets: [asset],
        ),
        asset: asset,
        platform: UpdatePlatform.windows,
      );
      return (dir, file, result);
    }

    test('打开成功后调用退出回调，让安装器接管', () async {
      final (_, file, result) = await setUpWindowsPackage();
      final service = _FakeUpdateService(result, file);
      var quits = 0;
      final model = UpdateViewModel(
        service: service,
        platform: UpdatePlatform.windows,
        quitForInstall: () async => quits++,
      );
      addTearDown(model.dispose);
      await model.check(localVersion: '1.0.0');

      expect(await model.openDownloaded(), isNull);
      expect(service.openedFile?.path, file.path);
      await Future<void>.delayed(Duration.zero);
      expect(quits, 1);
    });

    test('打开失败时保留当前进程并返回错误', () async {
      final (_, file, result) = await setUpWindowsPackage();
      final service = _FakeUpdateService(result, file, openOk: false);
      var quits = 0;
      final model = UpdateViewModel(
        service: service,
        platform: UpdatePlatform.windows,
        quitForInstall: () async => quits++,
      );
      addTearDown(model.dispose);
      await model.check(localVersion: '1.0.0');

      expect(
        await model.openDownloaded(),
        'update.could_not_open_the_package',
      );
      await Future<void>.delayed(Duration.zero);
      expect(quits, 0);
    });

    test('没有退出回调时（移动端）只打开安装包', () async {
      final (_, file, result) = await setUpWindowsPackage();
      final service = _FakeUpdateService(result, file);
      final model = UpdateViewModel(
        service: service,
        platform: UpdatePlatform.windows,
      );
      addTearDown(model.dispose);
      await model.check(localVersion: '1.0.0');

      expect(await model.openDownloaded(), isNull);
      expect(service.openedFile?.path, file.path);
    });
  });

  test('update result compares local and remote versions', () {
    const release = UpdateRelease(
      version: '1.1.0',
      tagName: 'v1.1.0',
      name: 'deer 1.1.0',
      notes: '',
      htmlUrl: 'https://example.com',
      assets: [],
    );
    final result = UpdateCheckResult(
      localVersion: AppVersion.parse('1.0.0'),
      remoteVersion: AppVersion.parse(release.version),
      release: release,
      asset: null,
      platform: UpdatePlatform.linux,
    );
    expect(result.hasUpdate, isTrue);
    expect(result.hasAsset, isFalse);
    expect(result.downloadUrl, 'https://example.com');
  });

  group('rurss 更新源', () {
    final envelope = {
      'code': 0,
      'message': 'ok',
      'data': {
        'id': 3,
        'platform': 'android',
        'version': '1.3.0',
        'version_code': 13,
        'download_url': 'https://rurss.example.com/uploads/deer-android.apk',
        'file_name': 'deer-android.apk',
        'file_size': 43210000,
        'changelog': '修复若干问题',
        'release_date': '2026-11-18 10:00:00',
      },
      'requestId': 'req_1',
    };

    test('convert 把信封转成 deer 认识的格式且不映射 version_code 到 build', () {
      final converted = RurssUpdateSource.convert(envelope);
      final release = UpdateFeedParser.parseRelease(converted);
      expect(release.version, '1.3.0');
      expect(release.build, isNull);
      expect(release.notes, '修复若干问题');
      expect(release.publishedAt, DateTime.parse('2026-11-18 10:00:00'));
      expect(release.assets.length, 1);
      expect(release.assets.first.name, 'deer-android.apk');
      expect(
        release.assets.first.url,
        'https://rurss.example.com/uploads/deer-android.apk',
      );
      expect(release.assets.first.size, 43210000);
    });

    test('无版本或业务错误时抛出对应异常', () {
      expect(
        () => RurssUpdateSource.convert({'code': 0, 'data': null}),
        throwsA(isA<UpdateNoReleaseException>()),
      );
      expect(
        () => RurssUpdateSource.convert({'code': 40400, 'message': 'not found'}),
        throwsA(isA<UpdateException>()),
      );
    });

    test('UpdateService 通过 jsonLoader 读取 rurss 数据', () async {
      final service = UpdateService(
        jsonLoader: () async => RurssUpdateSource.convert(envelope),
      );
      final result = await service.check(
        localVersion: '1.2.0',
        platform: UpdatePlatform.android,
      );
      expect(result.hasUpdate, isTrue);
      expect(result.asset?.name, 'deer-android.apk');
      expect(result.downloadUrl, 'https://rurss.example.com/uploads/deer-android.apk');
    });

    test('fetchJson 请求正确的路径并把平台名转成小写', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      Uri? requested;
      server.listen((request) async {
        requested = request.uri;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(envelope));
        await request.response.close();
      });

      final baseUrl = 'http://127.0.0.1:${server.port}/';
      final converted = await RurssUpdateSource.fetchJson(
        baseUrl,
        UpdatePlatform.macOS,
      );
      expect(requested?.path, '/api/versions/latest');
      expect(requested?.queryParameters['platform'], 'macos');
      expect(UpdateFeedParser.parseRelease(converted).version, '1.3.0');
    });

    test('rurss 返回 404 时 UpdateViewModel 回退到 GitHub 源', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.statusCode = 404;
        await request.response.close();
      });

      final fallback = const UpdateAsset(
        name: 'deer-linux-x64.tar.gz',
        url: 'https://github.com/example/deer-linux-x64.tar.gz',
        size: 10,
      );
      final fallbackResult = UpdateCheckResult(
        localVersion: AppVersion.parse('1.0.0'),
        remoteVersion: AppVersion.parse('1.1.0'),
        release: UpdateRelease(
          version: '1.1.0',
          tagName: 'v1.1.0',
          name: 'deer 1.1.0',
          notes: '',
          htmlUrl: 'https://github.com/example',
          assets: [fallback],
        ),
        asset: fallback,
        platform: UpdatePlatform.linux,
      );
      final model = UpdateViewModel(
        service: _FakeUpdateService(fallbackResult, null),
        platform: UpdatePlatform.linux,
        readUpdateBaseUrl: () => 'http://127.0.0.1:${server.port}',
      );
      addTearDown(model.dispose);

      await model.check(localVersion: '1.0.0');

      expect(model.status, UpdateStatus.available);
      expect(resultAsset(model), fallback.name);
    });
  });
}

String? resultAsset(UpdateViewModel model) => model.result?.asset?.name;

class _FakeUpdateService extends UpdateService {
  final UpdateCheckResult result;
  final File? cached;
  final bool shareOk;
  bool openOk;
  File? openedFile;

  _FakeUpdateService(
    this.result,
    this.cached, {
    this.shareOk = true,
    this.openOk = true,
  });

  @override
  Future<bool> shareDownloaded(File file) async => shareOk;

  @override
  Future<void> openDownloaded(File file) async {
    if (!openOk) {
      throw const UpdateException('update.could_not_open_the_package');
    }
    openedFile = file;
  }

  @override
  Future<UpdateCheckResult> check({
    required String localVersion,
    String? localBuild,
    UpdatePlatform? platform,
    String? architecture,
  }) async => result;

  @override
  Future<File?> findCached(
    UpdateAsset asset, {
    required String version,
    Directory? directory,
  }) async => cached;
}
