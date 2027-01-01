import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:deer/nearby/nearby_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _rawFrame(Map<String, dynamic> header, List<int> payload) {
  final headerBytes = utf8.encode(jsonEncode(header));
  final bodyLen = 4 + headerBytes.length + payload.length;
  final out = Uint8List(4 + bodyLen);
  final view = ByteData.sublistView(out);
  view.setUint32(0, bodyLen);
  view.setUint32(4, headerBytes.length);
  out.setRange(8, 8 + headerBytes.length, headerBytes);
  if (payload.isNotEmpty) {
    out.setRange(8 + headerBytes.length, out.length, payload);
  }
  return out;
}

void main() {
  late ServerSocket server;
  late Socket client;
  late LanConnection sender;
  late LanConnection receiver;

  setUp(() async {
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final accepted = server.first;
    client = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    final serverSide = await accepted;
    sender = LanConnection(client);
    receiver = LanConnection(serverSide);
  });

  tearDown(() async {
    try {
      await sender.close();
    } catch (_) {}
    try {
      await receiver.close();
    } catch (_) {}
    try {
      await server.close();
    } catch (_) {}
  });

  test('大块负载与普通帧混合发送时内容完整且顺序不变', () async {
    final source = Uint8List(nearbyChunkSize * 3 + 4096);
    for (var i = 0; i < source.length; i++) {
      source[i] = i % 251;
    }
    final expected = <Uint8List>[];
    var offset = 0;
    while (offset < source.length) {
      final remain = source.length - offset;
      final want = remain < nearbyChunkSize ? remain : nearbyChunkSize;
      final start = offset;
      final n = await sender.sendPayloadFrame(
        {'t': 'file-chunk', 'index': expected.length},
        want,
        (buffer, bufferOffset) async {
          buffer.setRange(bufferOffset, bufferOffset + want, source, start);
          return want;
        },
        flush: false,
      );
      expect(n, want);
      expected.add(Uint8List.fromList(source.sublist(start, start + n)));
      offset += n;
    }
    await sender.sendFrame({'t': 'file-done'});

    final got = <Uint8List>[];
    while (true) {
      final frame = await receiver.readFrame();
      if (frame.type == 'file-done') break;
      expect(frame.type, 'file-chunk');
      expect(frame.header['index'], got.length);
      got.add(frame.payload);
    }
    expect(got.length, expected.length);
    final merged = <int>[];
    for (final chunk in got) {
      merged.addAll(chunk);
    }
    expect(merged, source);
  });

  test('sendPayloadFrame 空读不发帧，短读按实际长度成帧', () async {
    final sent = await sender.sendPayloadFrame(
      {'t': 'file-chunk', 'id': 'a'},
      100,
      (buffer, offset) async {
        buffer.setRange(offset, offset + 7, [1, 2, 3, 4, 5, 6, 7]);
        return 7;
      },
    );
    expect(sent, 7);
    final empty = await sender.sendPayloadFrame(
      {'t': 'file-chunk', 'id': 'a'},
      100,
      (buffer, offset) async => 0,
    );
    expect(empty, 0);
    await sender.sendFrame({'t': 'file-done', 'id': 'a'});

    final first = await receiver.readFrame();
    expect(first.type, 'file-chunk');
    expect(first.payload, [1, 2, 3, 4, 5, 6, 7]);
    final second = await receiver.readFrame();
    expect(second.type, 'file-done');
  });

  test('接收端能拼接被任意切碎的帧，也能一次收下连续多帧', () async {
    final payload = List<int>.generate(300, (i) => (i * 7) % 251);
    final frame1 = _rawFrame({'t': 'file-chunk', 'id': 'x'}, payload);
    final frame2 = _rawFrame({'t': 'text', 'id': 'y'}, <int>[]);

    // 把第一帧切成 1~7 字节的小片逐个写入，覆盖帧头/帧体跨块拼接。
    const pattern = [1, 2, 3, 1, 5, 2, 7];
    var offset = 0;
    var index = 0;
    while (offset < frame1.length) {
      final len = pattern[index % pattern.length];
      final end = (offset + len).clamp(0, frame1.length);
      client.add(frame1.sublist(offset, end));
      await client.flush();
      await Future<void>.delayed(const Duration(milliseconds: 1));
      offset = end;
      index++;
    }
    // 第二帧与一个额外的小帧连在一起写入，模拟 TCP 合包。
    final frame3 = _rawFrame({'t': 'file-done', 'id': 'z'}, <int>[]);
    client.add(<int>[...frame2, ...frame3]);
    await client.flush();

    final got1 = await receiver.readFrame();
    expect(got1.type, 'file-chunk');
    expect(got1.header['id'], 'x');
    expect(got1.payload, payload);
    final got2 = await receiver.readFrame();
    expect(got2.type, 'text');
    expect(got2.header['id'], 'y');
    expect(got2.payload, isEmpty);
    final got3 = await receiver.readFrame();
    expect(got3.type, 'file-done');
  });

  test('超过上限的帧长度会被拒绝', () async {
    client.add([0x7f, 0xff, 0xff, 0xff]);
    await client.flush();
    await expectLater(receiver.readFrame(), throwsA(isA<FormatException>()));
  });
}
