import 'dart:io';
import 'dart:typed_data';

import 'package:deer/rss/rss_fetcher.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// 统计资产加载请求里是否出现 cacert.pem（flutter_test 会拦截真实网络，
  /// 但资产 channel 的调用仍可观察，足以验证 http 源不依赖证书）。
  int cacertLoads = 0;

  setUp(() {
    cacertLoads = 0;
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      final text = String.fromCharCodes(
        message?.buffer.asUint8List(
              message.offsetInBytes,
              message.lengthInBytes,
            ) ??
            Uint8List(0),
      );
      if (text.contains('cacert.pem')) cacertLoads++;
      // 返回 null 让 rootBundle.load 抛异常，模拟证书资产缺失。
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMessageHandler('flutter/assets', null);
  });

  test('http 源不触发证书资产加载', () async {
    // 网络被 flutter_test 拦截返回 400，此处只关心有没有去加载证书资产。
    await RssFetcher.fetch('http://192.168.1.1/feed');
    expect(cacertLoads, 0);
  });

  test('证书资产缺失时回退系统信任库，不抛异常', () async {
    final client = await RssFetcher.newHttpClient();
    expect(cacertLoads, 1);
    expect(client, isA<HttpClient>());
    client.close();
  });
}
