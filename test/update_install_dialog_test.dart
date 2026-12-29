import 'dart:io';

import 'package:deer/services/update/update_models.dart';
import 'package:deer/services/update/update_platform.dart';
import 'package:deer/services/update/update_service.dart';
import 'package:deer/state/update_view_model.dart';
import 'package:deer/ui/dialogs/update_dialog.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeUpdateService extends UpdateService {
  final UpdateCheckResult result;
  final File cached;
  File? openedFile;

  _FakeUpdateService(this.result, this.cached);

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

  @override
  Future<void> openDownloaded(File file) async {
    openedFile = file;
  }
}

void main() {
  Future<(File, _FakeUpdateService, UpdateViewModel, List<int>)> prepare(
    WidgetTester tester, {
    required UpdatePlatform platform,
    required String packageName,
    bool withQuit = true,
  }) async {
    final dir = Directory.systemTemp.createTempSync('deer-update-dialog-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/$packageName')..writeAsBytesSync([1, 2, 3]);
    final asset = UpdateAsset(
      name: packageName,
      url: 'https://example.com/$packageName',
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
      platform: platform,
    );
    final service = _FakeUpdateService(result, file);
    final quits = <int>[];
    final model = UpdateViewModel(
      service: service,
      platform: platform,
      quitForInstall: withQuit ? () async => quits.add(1) : null,
    );
    addTearDown(model.dispose);
    await model.check(localVersion: '1.0.0');
    expect(model.status, UpdateStatus.downloaded);
    return (file, service, model, quits);
  }

  Future<void> openDialog(WidgetTester tester, UpdateViewModel model) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.linux,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showUpdateDialog(context, model),
                child: const Text('open-update'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open-update'));
    await tester.pumpAndSettle();
  }

  testWidgets('桌面端打开安装包前确认，取消则不退出也不打开', (tester) async {
    final (file, service, model, quits) = await prepare(
      tester,
      platform: UpdatePlatform.windows,
      packageName: 'deer-windows-x64-setup.exe',
    );
    await openDialog(tester, model);

    await tester.tap(find.text('打开安装包'));
    await tester.pumpAndSettle();
    expect(find.text('退出并安装更新'), findsOneWidget);
    expect(service.openedFile, isNull);
    expect(quits, isEmpty);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('退出并安装更新'), findsNothing);
    expect(service.openedFile, isNull);
    expect(quits, isEmpty);
    expect(file.existsSync(), isTrue);
  });

  testWidgets('桌面端确认后打开安装包并请求退出', (tester) async {
    final (file, service, model, quits) = await prepare(
      tester,
      platform: UpdatePlatform.windows,
      packageName: 'deer-windows-x64-setup.exe',
    );
    await openDialog(tester, model);

    await tester.tap(find.text('打开安装包'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('退出并安装'));
    await tester.pumpAndSettle();

    expect(service.openedFile?.path, file.path);
    expect(quits, [1]);
  });

  testWidgets('移动端打开安装包不弹退出确认', (tester) async {
    final (file, service, model, _) = await prepare(
      tester,
      platform: UpdatePlatform.android,
      packageName: 'deer-android.apk',
      withQuit: false,
    );
    await openDialog(tester, model);

    await tester.tap(find.text('打开安装包'));
    await tester.pumpAndSettle();

    expect(find.text('退出并安装更新'), findsNothing);
    expect(service.openedFile?.path, file.path);
  });
}
