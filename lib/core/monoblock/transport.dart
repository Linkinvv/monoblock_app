import 'dart:async';
import 'dart:typed_data';

/// Низкоуровневый байтовый канал к моноблоку (USB CDC или TCP).
abstract class MonoblockTransport {
  /// Поток принятых байтов.
  Stream<Uint8List> get data;

  /// Поток событий (открыт/закрыт/USB подключён).
  Stream<String> get events;

  Future<bool> open(String name, {int baud = 9600});

  void write(Uint8List bytes);

  Future<void> close();
  Future<void> dispose();
}

/// Описание USB-устройства (для выбора порта).
class UsbDeviceInfo {
  final String name;
  final int vid;
  final int pid;
  final String manufacturer;
  final String product;
  final bool granted;
  const UsbDeviceInfo({
    required this.name,
    required this.vid,
    required this.pid,
    required this.manufacturer,
    required this.product,
    required this.granted,
  });

  bool get isStm32 => vid == 0x0483 && pid == 0x5740;

  String get title {
    final vp = '${vid.toRadixString(16).padLeft(4, '0')}:'
        '${pid.toRadixString(16).padLeft(4, '0')}';
    final d = [manufacturer, product].where((s) => s.isNotEmpty).join(' ');
    return '$vp  ${d.isEmpty ? 'USB-устройство' : d}';
  }
}