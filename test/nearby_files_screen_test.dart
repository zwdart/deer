import 'dart:io';

import 'package:deer/core/paths.dart';
import 'package:deer/nearby/nearby_controller.dart';
import 'package:deer/nearby/nearby_models.dart';
import 'package:deer/ui/screens/nearby_files_screen.dart';
import 'package:deer/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _FakeNearby extends NearbyController {
  _FakeNearby([List<NearbyManagedFile>? initial])
    : files = List.of(initial ?? const []),
      super(
        AppPaths()..dataDir = Directory.systemTemp.path,
        deviceName: () => '测试机',
        preferredPort: 0,
      );

  List<NearbyManagedFile> files;
  final List<List<String>> deleteCalls = [];

  @override
  Future<List<NearbyManagedFile>> nearbyManagedFiles() async =>
      List.of(files);

  @override
  Future<NearbyFileDeleteResult> deleteNearbyFiles(
    Iterable<String> filePaths,
  ) async {
    final list = filePaths.toList();
    deleteCalls.add(list);
    final targets = [
      for (final f in files)
        if (list.contains(f.path) && f.deletable) f,
    ];
    files = [
      for (final f in files)
        if (!targets.any((t) => t.path == f.path)) f,
    ];
    return NearbyFileDeleteResult(
      deleted: targets.length,
      freedBytes: targets.fold(0, (sum, f) => sum + f.size),
      skipped: list.length - targets.length,
    );
  }
}

NearbyManagedFile _file(
  String name, {
  required int size,
  required DateTime modifiedAt,
  NearbyManagedFileSource source = NearbyManagedFileSource.sent,
  bool referenced = false,
  bool active = false,
}) {
  return NearbyManagedFile(
    path: '/data/$name',
    name: name,
    size: size,
    modifiedAt: modifiedAt,
    source: source,
    referenced: referenced,
    active: active,
  );
}

Future<void> _pumpUi(WidgetTester tester, {int times = 8}) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _pumpScreen(
  WidgetTester tester,
  _FakeNearby controller, {
  Size size = const Size(900, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider<NearbyController>.value(
      value: controller,
      child: MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.linux,
        ),
        home: const NearbyFilesScreen(),
      ),
    ),
  );
  await _pumpUi(tester);
}

double _top(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dy;

void main() {
  testWidgets('无托管文件时展示空状态并禁用全部删除', (tester) async {
    final controller = _FakeNearby();
    addTearDown(controller.dispose);
    await _pumpScreen(tester, controller);

    expect(find.text('清理缓存'), findsOneWidget);
    expect(find.text('暂无缓存文件'), findsOneWidget);
    expect(find.text('近聊发送或接收的文件副本会显示在这里'), findsOneWidget);
    expect(find.text('多选'), findsNothing);
    final deleteAll = tester.widget<TextButton>(
      find.ancestor(
        of: find.text('全部删除'),
        matching: find.byType(TextButton),
      ),
    );
    expect(deleteAll.onPressed, isNull);
  });

  testWidgets('支持按时间和大小排序并切换升降序', (tester) async {
    final controller = _FakeNearby([
      _file(
        '旧文件.bin',
        size: 100,
        modifiedAt: DateTime(2026, 1, 1, 8),
        source: NearbyManagedFileSource.received,
      ),
      _file(
        '中间文件.bin',
        size: 300,
        modifiedAt: DateTime(2026, 1, 2, 8),
        referenced: true,
      ),
      _file('新文件.bin', size: 50, modifiedAt: DateTime(2026, 1, 3, 8)),
    ]);
    addTearDown(controller.dispose);
    await _pumpScreen(tester, controller);

    expect(_top(tester, '新文件.bin'), lessThan(_top(tester, '中间文件.bin')));
    expect(_top(tester, '中间文件.bin'), lessThan(_top(tester, '旧文件.bin')));

    await tester.tap(find.text('大小'));
    await _pumpUi(tester);
    expect(_top(tester, '中间文件.bin'), lessThan(_top(tester, '旧文件.bin')));
    expect(_top(tester, '旧文件.bin'), lessThan(_top(tester, '新文件.bin')));

    await tester.tap(find.text('大小'));
    await _pumpUi(tester);
    expect(_top(tester, '新文件.bin'), lessThan(_top(tester, '旧文件.bin')));
    expect(_top(tester, '旧文件.bin'), lessThan(_top(tester, '中间文件.bin')));

    await tester.tap(find.text('时间'));
    await _pumpUi(tester);
    expect(_top(tester, '新文件.bin'), lessThan(_top(tester, '中间文件.bin')));
    expect(_top(tester, '中间文件.bin'), lessThan(_top(tester, '旧文件.bin')));
  });

  testWidgets('展示文件信息，引用文件删除前提醒，取消不删除', (tester) async {
    final controller = _FakeNearby([
      _file(
        '报告.pdf',
        size: 2048,
        modifiedAt: DateTime(2026, 12, 27, 10, 30),
        source: NearbyManagedFileSource.received,
        referenced: true,
      ),
      _file(
        '草稿.bin',
        size: 512,
        modifiedAt: DateTime(2026, 12, 26, 9, 0),
        source: NearbyManagedFileSource.staged,
        referenced: true,
        active: true,
      ),
    ]);
    addTearDown(controller.dispose);
    await _pumpScreen(tester, controller);

    expect(find.text('报告.pdf'), findsOneWidget);
    expect(find.text('草稿.bin'), findsOneWidget);
    expect(find.textContaining('2.0 KB'), findsOneWidget);
    expect(find.text('收到'), findsOneWidget);
    expect(find.text('待发送'), findsOneWidget);
    expect(find.text('聊天中'), findsNWidgets(2));
    expect(find.text('使用中'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('nearby-cache-delete-/data/草稿.bin')),
      findsNothing,
    );
    expect(find.byType(Tooltip), findsWidgets);

    final deleteReport = find.byKey(
      const ValueKey('nearby-cache-delete-/data/报告.pdf'),
    );
    await tester.tap(deleteReport);
    await _pumpUi(tester);
    expect(find.text('删除缓存文件？'), findsOneWidget);
    expect(find.textContaining('确定删除“报告.pdf”？将释放 2.0 KB。'), findsOneWidget);
    expect(
      find.textContaining('部分文件仍被聊天记录引用，删除后对应消息将无法打开或转发'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await _pumpUi(tester);
    expect(controller.deleteCalls, isEmpty);
    expect(find.text('报告.pdf'), findsOneWidget);

    await tester.tap(deleteReport);
    await _pumpUi(tester);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await _pumpUi(tester);
    expect(controller.deleteCalls, [
      ['/data/报告.pdf'],
    ]);
    expect(find.text('报告.pdf'), findsNothing);
    expect(find.text('已删除 1 个，释放 2.0 KB'), findsOneWidget);
  });

  testWidgets('多选支持全选、跳过使用中文件并批量删除', (tester) async {
    final controller = _FakeNearby([
      _file(
        'a.bin',
        size: 100,
        modifiedAt: DateTime(2026, 1, 3),
      ),
      _file(
        'b.bin',
        size: 200,
        modifiedAt: DateTime(2026, 1, 2),
        source: NearbyManagedFileSource.received,
        referenced: true,
      ),
      _file(
        'c.bin',
        size: 300,
        modifiedAt: DateTime(2026, 1, 1),
        source: NearbyManagedFileSource.staged,
        referenced: true,
        active: true,
      ),
    ]);
    addTearDown(controller.dispose);
    await _pumpScreen(tester, controller);

    await tester.tap(find.text('多选'));
    await _pumpUi(tester);
    expect(find.text('已选 0 项'), findsOneWidget);
    expect(find.text('全选'), findsOneWidget);

    final activeCheckbox = tester.widget<Checkbox>(
      find.byKey(const ValueKey('nearby-cache-checkbox-/data/c.bin')),
    );
    expect(activeCheckbox.onChanged, isNull);

    await tester.tap(find.text('全选'));
    await _pumpUi(tester);
    expect(find.text('已选 2 项'), findsOneWidget);
    expect(find.text('删除 (2)'), findsOneWidget);

    await tester.tap(find.text('删除 (2)'));
    await _pumpUi(tester);
    expect(find.textContaining('确定删除所选的 2 个文件？将释放 300 B。'), findsOneWidget);
    expect(
      find.textContaining('部分文件仍被聊天记录引用'),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await _pumpUi(tester);

    expect(controller.deleteCalls.last.toSet(), {
      '/data/a.bin',
      '/data/b.bin',
    });
    expect(controller.files.map((f) => f.name), ['c.bin']);
    expect(find.text('a.bin'), findsNothing);
    expect(find.text('b.bin'), findsNothing);
    expect(find.text('c.bin'), findsOneWidget);
    expect(find.text('多选'), findsOneWidget);
    expect(find.text('已删除 2 个，释放 300 B'), findsOneWidget);
  });

  testWidgets('全部删除会提示并保留使用中的文件', (tester) async {
    final controller = _FakeNearby([
      _file(
        '可删.bin',
        size: 1024,
        modifiedAt: DateTime(2026, 1, 2),
        referenced: true,
      ),
      _file(
        '使用中.bin',
        size: 2048,
        modifiedAt: DateTime(2026, 1, 1),
        source: NearbyManagedFileSource.staged,
        active: true,
      ),
    ]);
    addTearDown(controller.dispose);
    await _pumpScreen(tester, controller);

    await tester.tap(find.text('全部删除'));
    await _pumpUi(tester);
    expect(find.textContaining('确定删除 1 个文件？将释放 1.0 KB。'), findsOneWidget);
    expect(find.textContaining('使用中的 1 个文件会被保留。'), findsOneWidget);
    expect(
      find.textContaining('部分文件仍被聊天记录引用'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await _pumpUi(tester);
    expect(controller.deleteCalls.last.toSet(), {
      '/data/可删.bin',
      '/data/使用中.bin',
    });
    expect(find.text('可删.bin'), findsNothing);
    expect(find.text('使用中.bin'), findsOneWidget);
    expect(find.text('已删除 1 个，释放 1.0 KB；1 个未删除'), findsOneWidget);
  });

  testWidgets('窄屏与长文件名下正常展示，多选底栏不溢出', (tester) async {
    final controller = _FakeNearby([
      _file(
        '这是一个非常非常长的文件名称用于验证窄屏布局不会溢出的测试文件.bin',
        size: 5 * 1024 * 1024,
        modifiedAt: DateTime(2026, 12, 27, 10),
        referenced: true,
      ),
      _file(
        '使用中.bin',
        size: 1024,
        modifiedAt: DateTime(2026, 12, 27, 9),
        source: NearbyManagedFileSource.staged,
        active: true,
      ),
    ]);
    addTearDown(controller.dispose);
    await _pumpScreen(tester, controller, size: const Size(360, 740));

    expect(tester.takeException(), isNull);
    expect(find.textContaining('这是一个非常非常长的文件名称'), findsOneWidget);
    expect(find.textContaining('5.0 MB'), findsWidgets);

    await tester.tap(find.text('多选'));
    await _pumpUi(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('全选'), findsOneWidget);
    expect(find.text('选择要删除的文件'), findsOneWidget);

    await tester.tap(find.text('全选'));
    await _pumpUi(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('删除 (1)'), findsOneWidget);
  });
}
