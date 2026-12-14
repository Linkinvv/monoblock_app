import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'transport.dart';

/// BLE-транспорт к шлюзу RS-232 <-> BLE (ESP32-C3, прошивка RS232GW).
///
/// Шлюз открывает NUS-сервис:
///   - write:  данные из приложения в прибор (RS-232)
///   - notify: данные из прибора в приложение
/// Баты передаются прозрачно; конфигурация шлюза (AT+UART и т.п.) — командой
/// AT+UART=... тоже через write (перехватывается самой прошивкой на ESP).
class BleTransport implements MonoblockTransport {
  final BluetoothDevice _device;
  BluetoothCharacteristic? _write;
  BluetoothCharacteristic? _notify;

  static const _svcUuid = '6e400001-b5a3-f393-e0a9-e50e24dcca9e';
  static const _writeUuid = '6e400002-b5a3-f393-e0a9-e50e24dcca9e';
  static const _notifyUuid = '6e400003-b5a3-f393-e0a9-e50e24dcca9e';

  final StreamController<Uint8List> _data = StreamController.broadcast();
  final StreamController<String> _events = StreamController.broadcast();
  /// Необязательный сборщик сырых входящих байт (диагностика).
  final List<Uint8List> rxRaw = [];

  BleTransport(this._device);

  @override
  Stream<Uint8List> get data => _data.stream;

  @override
  Stream<String> get events => _events.stream;

  @override
  Future<bool> open(String name, {int baud = 9600}) async {
    try {
      _events.add('Подключение к ${_device.platformName.isEmpty ? name : _device.platformName}…');
      // Не передаём mtu:null — иначе останется дефолт 23 байта (20 полезных),
      // и команды длиннее 20 байт (напр. AT+UART=38400,8,1,0) не пройдут.
      // Запрос MTU сам согласуется (шлюз RS232GW поддерживает 247).
      await _device.connect(timeout: const Duration(seconds: 12), license: License.nonprofit);
      _events.add('Подключено, ищем сервис NUS…');

      final services = await _device.discoverServices();
      BluetoothService? nus;
      for (final s in services) {
        if (s.uuid.toString().toLowerCase() == _svcUuid) {
          nus = s;
          break;
        }
      }
      if (nus == null) {
        _events.add('Ошибка: сервис RS232GW не найден');
        return false;
      }

      for (final c in nus.characteristics) {
        final u = c.uuid.toString().toLowerCase();
        if (u == _writeUuid) _write = c;
        if (u == _notifyUuid) _notify = c;
      }
      if (_write == null || _notify == null) {
        _events.add('Ошибка: характеристики NUS не найдены');
        return false;
      }

      await _notify!.setNotifyValue(true);
      // По BLE ответ моноблока приходит частями (несколько notify по ~240 б).
      // Склеиваем в один поток, чтобы FrameParser получал данные непрерывно.
      _notify!.lastValueStream.listen((v) {
        if (v == null) return;
        rxRaw.add(Uint8List.fromList(v));
        _data.add(Uint8List.fromList(v));
      });
      return true;
    } catch (e) {
      _events.add('Ошибка BLE: $e');
      return false;
    }
  }

  @override
  void write(Uint8List bytes) {
    _write?.write(bytes, withoutResponse: true).catchError((_) {});
  }

  @override
  Future<void> close() async {
    try {
      await _notify?.setNotifyValue(false);
    } catch (_) {}
    try {
      await _device.disconnect();
    } catch (_) {}
  }

  @override
  Future<void> dispose() async {
    await close();
    await _data.close();
    await _events.close();
  }

  /// Собрать диагностику приёма (диагностический текст для отправки).
  String diagnostics() {
    final b = StringBuffer();
    b.writeln('RAW RX фрагментов: ${rxRaw.length}');
    for (final c in rxRaw) {
      b.writeln(c.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' '));
    }
    return b.toString();
  }
}