import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:monoblock_app/core/monoblock/transport.dart';

/// TCP-транспорт для тестов — мост в Python к COM-порту (com_bridge.py).
class TcpSocketTransport implements MonoblockTransport {
  Socket? _sock;
  final _data = StreamController<Uint8List>.broadcast();
  final _events = StreamController<String>.broadcast();
  final _host = '127.0.0.1';
  final _port = 17001;
  StreamSubscription<Uint8List>? _sub;

  @override
  Stream<Uint8List> get data => _data.stream;
  @override
  Stream<String> get events => _events.stream;

  Future<Socket> _connect() async {
    final s = await Socket.connect(_host, _port, timeout: const Duration(seconds: 5));
    _sub = s.listen(
      (chunk) {
        // ignore: avoid_print
        print('  [tcprx] ${chunk.length} байт');
        _data.add(Uint8List.fromList(chunk));
      },
      onError: (e) => _events.add('ошибка: $e'),
      onDone: () => _events.add('закрыт'),
    );
    return s;
  }

  Future<bool> open(String name, {int baud = 9600}) async {
    try {
      // ignore: avoid_print
      print('  [open] подключаюсь $name');
      _sock = await _connect();
      // ignore: avoid_print
      print('  [open] сокет готов');
      return true;
    } catch (e) {
      _events.add('не удалось подключиться: $e');
      return false;
    }
  }

  @override
  void write(Uint8List bytes) => _sock?.add(bytes);

  @override
  Future<void> close() async {
    await _sub?.cancel();
    _sock?.close();
    await _data.close();
    await _events.close();
  }

  @override
  Future<void> dispose() async => close();
}