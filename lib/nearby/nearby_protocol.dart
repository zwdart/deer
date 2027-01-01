import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// 单帧上限：文件块 + 头信息留足余量。
const nearbyMaxFrame = 2 * 1024 * 1024;

/// 文件分块大小：较大的块能显著减少帧数、JSON 头与事件循环往返；
/// 接收端按帧长度读取，旧版本也能直接收下更大的帧。
const nearbyChunkSize = 512 * 1024;

/// 连续发送文件块时累计到这么多字节才 flush 一次，兼顾吞吐与内存占用。
const nearbyFlushThreshold = 2 * 1024 * 1024;

class LanFrame {
  final Map<String, dynamic> header;
  final Uint8List payload;

  const LanFrame(this.header, this.payload);

  String get type => header['t']?.toString() ?? '';
}

/// 长度前缀的二进制帧：
/// `[4字节总长][4字节头长][UTF-8 JSON 头][二进制负载]`
/// 同一连接上文字、控制消息和文件分块共用一条流，不再单开传输端口。
class LanConnection {
  final Socket socket;
  late final StreamIterator<Uint8List> _it;

  /// 已收到、尚未组帧的 socket 数据块。用块队列 + 读偏移代替整段 List 缓冲，
  /// 避免每帧对剩余数据做搬移。
  final ListQueue<Uint8List> _rxQueue = ListQueue<Uint8List>();
  int _rxOffset = 0;
  int _rxAvailable = 0;

  Future<void> _writeChain = Future<void>.value();
  bool _closed = false;

  DateTime lastInbound = DateTime.now();
  DateTime lastOutbound = DateTime.now();

  /// 等待对端回执的文本消息。
  final Map<String, Completer<void>> pendingAcks = {};

  LanConnection(this.socket) {
    _it = StreamIterator<Uint8List>(socket);
    // 写入失败时 Socket 除了让读流报错，还会把同一个错误写进 done future；
    // 不监听会在当前 Zone 变成未捕获异常。
    unawaited(socket.done.catchError((_) {}));
  }

  bool get closed => _closed;

  Future<Uint8List> _readExact(int n) async {
    while (_rxAvailable < n) {
      final hasNext = await _it.moveNext();
      if (!hasNext) throw const SocketException('连接已关闭');
      final chunk = _it.current;
      if (chunk.isEmpty) continue;
      _rxQueue.add(chunk);
      _rxAvailable += chunk.length;
    }
    final out = Uint8List(n);
    var filled = 0;
    while (filled < n) {
      final head = _rxQueue.first;
      final take = math.min(head.length - _rxOffset, n - filled);
      out.setRange(filled, filled + take, head, _rxOffset);
      filled += take;
      _rxOffset += take;
      _rxAvailable -= take;
      if (_rxOffset >= head.length) {
        _rxQueue.removeFirst();
        _rxOffset = 0;
      }
    }
    return out;
  }

  Future<LanFrame> readFrame() async {
    final lenBytes = await _readExact(4);
    final len = ByteData.sublistView(lenBytes).getUint32(0);
    if (len < 4 || len > nearbyMaxFrame) {
      throw const FormatException('帧长度非法');
    }
    final body = await _readExact(len);
    final headerLen = ByteData.sublistView(body, 0, 4).getUint32(0);
    if (headerLen == 0 || headerLen > len - 4) {
      throw const FormatException('帧头长度非法');
    }
    final raw = jsonDecode(utf8.decode(body.sublist(4, 4 + headerLen)));
    if (raw is! Map) throw const FormatException('帧头不是对象');
    lastInbound = DateTime.now();
    return LanFrame(
      Map<String, dynamic>.from(raw),
      Uint8List.sublistView(body, 4 + headerLen),
    );
  }

  Future<void> _enqueue(Uint8List bytes, {required bool flush}) {
    final task = _writeChain.then((_) async {
      if (_closed) throw const SocketException('连接已关闭');
      socket.add(bytes);
      if (flush) await socket.flush();
      lastOutbound = DateTime.now();
    });
    _writeChain = task.then<void>((_) {}, onError: (_) {});
    return task;
  }

  Future<void> sendFrame(Map<String, dynamic> header, [Uint8List? payload]) {
    final headerBytes = utf8.encode(jsonEncode(header));
    final payloadLen = payload?.length ?? 0;
    final bodyLen = 4 + headerBytes.length + payloadLen;
    if (bodyLen > nearbyMaxFrame) {
      throw const FormatException('帧过大');
    }
    final bytes = Uint8List(4 + bodyLen);
    final view = ByteData.sublistView(bytes);
    view.setUint32(0, bodyLen);
    view.setUint32(4, headerBytes.length);
    bytes.setRange(8, 8 + headerBytes.length, headerBytes);
    if (payload != null && payloadLen > 0) {
      bytes.setRange(8 + headerBytes.length, bytes.length, payload);
    }
    return _enqueue(bytes, flush: true);
  }

  /// 发送带二进制负载的帧：负载由 [readInto] 直接写入帧缓冲的 [offset] 处，
  /// 避免先把文件读成一块再整帧拷贝。[maxPayload] 为本次负载上限；
  /// [readInto] 返回 0 表示没有数据（此时不发送空帧）。返回实际发送的负载长度。
  Future<int> sendPayloadFrame(
    Map<String, dynamic> header,
    int maxPayload,
    Future<int> Function(Uint8List buffer, int offset) readInto, {
    bool flush = true,
  }) async {
    final headerBytes = utf8.encode(jsonEncode(header));
    if (4 + headerBytes.length + maxPayload > nearbyMaxFrame) {
      throw const FormatException('帧过大');
    }
    final bytes = Uint8List(8 + headerBytes.length + maxPayload);
    final actual = await readInto(bytes, 8 + headerBytes.length);
    if (actual <= 0) return 0;
    if (actual > maxPayload) {
      throw StateError('readInto 返回长度超过负载上限');
    }
    final bodyLen = 4 + headerBytes.length + actual;
    final view = ByteData.sublistView(bytes);
    view.setUint32(0, bodyLen);
    view.setUint32(4, headerBytes.length);
    bytes.setRange(8, 8 + headerBytes.length, headerBytes);
    final frame = actual == maxPayload
        ? bytes
        : Uint8List.sublistView(bytes, 0, 4 + bodyLen);
    await _enqueue(frame, flush: flush);
    return actual;
  }

  /// 把此前未 flush 的写入推到系统缓冲，与 [sendFrame] 共用同一条写队列。
  Future<void> flush() {
    final task = _writeChain.then((_) async {
      if (_closed) throw const SocketException('连接已关闭');
      await socket.flush();
      lastOutbound = DateTime.now();
    });
    _writeChain = task.then<void>((_) {}, onError: (_) {});
    return task;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _rxQueue.clear();
    _rxOffset = 0;
    _rxAvailable = 0;
    for (final c in pendingAcks.values) {
      if (!c.isCompleted) c.completeError(const SocketException('连接已关闭'));
    }
    pendingAcks.clear();
    try {
      socket.destroy();
    } catch (_) {}
    try {
      await _it.cancel();
    } catch (_) {}
  }
}
