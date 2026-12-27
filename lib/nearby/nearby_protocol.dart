import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 单帧上限：64KB 文件块 + 头信息留足余量。
const nearbyMaxFrame = 2 * 1024 * 1024;
const nearbyChunkSize = 64 * 1024;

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
  final List<int> _buffer = [];
  Future<void> _writeChain = Future<void>.value();
  bool _closed = false;

  DateTime lastInbound = DateTime.now();
  DateTime lastOutbound = DateTime.now();

  /// 等待对端回执的文本消息。
  final Map<String, Completer<void>> pendingAcks = {};

  LanConnection(this.socket) {
    _it = StreamIterator<Uint8List>(socket);
  }

  bool get closed => _closed;

  Future<Uint8List> _readExact(int n) async {
    while (_buffer.length < n) {
      final hasNext = await _it.moveNext();
      if (!hasNext) throw const SocketException('连接已关闭');
      _buffer.addAll(_it.current);
    }
    final out = Uint8List.fromList(_buffer.sublist(0, n));
    _buffer.removeRange(0, n);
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
    final task = _writeChain.then((_) async {
      if (_closed) throw const SocketException('连接已关闭');
      socket.add(bytes);
      await socket.flush();
      lastOutbound = DateTime.now();
    });
    _writeChain = task.then<void>((_) {}, onError: (_) {});
    return task;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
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
