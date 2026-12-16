import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'transport.dart';

/// USB-мост через нативный плагин (MethodChannel `monoblock/usb`) —
/// порт из UsbSerialBridge.kt (C:\neiro\LiftDB).
class UsbTransport implements MonoblockTransport {
  static const MethodChannel _ch = MethodChannel('monoblock/usb');
  static const EventChannel _ev = EventChannel('monoblock/usb_events');

  final StreamController<Uint8List> _data = StreamController.broadcast();
  final StreamController<String> _events = StreamController.broadcast();
  final StreamController<String> _usbEvents = StreamController.broadcast();
  StreamSubscription<dynamic>? _sub;

  UsbTransport() {
    _sub = _ev.receiveBroadcastStream().listen(_onEvent, onError: (Object e) {
      _events.add('ошибка USB: $e');
    });
  }

  void _onEvent(dynamic event) {
    if (event is! Map) return;
    switch (event['type']) {
      case 'data':
        final bytes = event['data'];
        if (bytes is Uint8List) _data.add(bytes);
        break;
      case 'opened':
        _events.add('порт открыт (${event['baud']} бод)');
        break;
      case 'attached':
        _events.add('USB: устройство подключено (${event['name']})');
        _usbEvents.add('attached');
        break;
      case 'detached':
        _events.add('USB: устройство отключено');
        _usbEvents.add('detached');
        break;
    }
  }

  @override
  Stream<Uint8List> get data => _data.stream;

  @override
  Stream<String> get events => _events.stream;

  Stream<String> get usbEvents => _usbEvents.stream;

  static Future<List<UsbDeviceInfo>> list() async {
    try {
      final res = await _ch.invokeListMethod<dynamic>('list');
      if (res == null) return [];
      return res.whereType<Map>().map((m) {
        return UsbDeviceInfo(
          name: (m['name'] as String?) ?? '',
          vid: (m['vid'] as int?) ?? 0,
          pid: (m['pid'] as int?) ?? 0,
          manufacturer: (m['manufacturer'] as String?) ?? '',
          product: (m['product'] as String?) ?? '',
          granted: (m['granted'] as bool?) ?? false,
        );
      }).where((d) => d.name.isNotEmpty).toList();
    } catch (_) {
      return [];
    }
  }

  Future<bool> hasPermission(String name) async {
    try {
      return await _ch.invokeMethod<bool>('hasPermission', {'name': name}) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestPermission(String name, {int baud = 9600}) async {
    try {
      return await _ch.invokeMethod<bool>('request', {'name': name, 'baud': baud}) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Диагностический лог моста (текст) для отправки сообщением.
  Future<String> getLog() async {
    try {
      return (await _ch.invokeMethod<String>('getLog')) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Открыть системное меню «Поделиться» с логом.
  Future<void> shareLog() async {
    try {
      await _ch.invokeMethod('shareLog');
    } catch (_) {}
  }

  /// Добавить строку в общий буфер лога моста (для кнопки «Отправить лог»).
  Future<void> dartLog(String msg) async {
    try {
      await _ch.invokeMethod('dartLog', {'msg': msg});
    } catch (_) {}
  }

  @override
  Future<bool> open(String name, {int baud = 9600}) async {
    try {
      return await _ch.invokeMethod<bool>('open', {'name': name, 'baud': baud}) ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  void write(Uint8List bytes) {
    _ch.invokeMethod<void>('write', {'data': bytes});
  }

  @override
  Future<void> close() async {
    try {
      await _ch.invokeMethod('close');
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    await _sub?.cancel();
    await _data.close();
    await _events.close();
    await _usbEvents.close();
  }
}