import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../core/monoblock/device.dart';
import '../core/monoblock/app_controller.dart';
import '../core/monoblock/ble_transport.dart';
import '../theme.dart';
import 'home_shell.dart';

/// Экран выбора BLE-шлюза RS232GW и подключения к нему (тестовый BLE-вариант).
class BlePortScreen extends StatefulWidget {
  const BlePortScreen({super.key});

  @override
  State<BlePortScreen> createState() => _BlePortScreenState();
}

class _BlePortScreenState extends State<BlePortScreen> {
  List<ScanResult> _found = [];
  bool _scanning = false;
  bool _connecting = false;
  String? _error;
  String _status = 'Ожидание устройства';
  StreamSubscription<List<ScanResult>>? _scanSub;
  final List<String> _diag = []; // собранная диагностика чтения (RD-строки)

  @override
  void initState() {
    super.initState();
    _ensurePermissions();
  }

  @override
  void dispose() {
    _scanSub?.cancel();
    super.dispose();
  }

  /// Отправить AT-команду шлюзу (короткое подключение) и показать ответ.
  Future<void> _menuAction(String action, BluetoothDevice dev) async {
    final cmd = switch (action) {
      'at38400' => 'AT+UART=38400,8,1,0',
      'at9600' => 'AT+UART=9600,8,1,0',
      'atq' => 'AT+UART?',
      _ => 'AT',
    };
    setState(() {
      _connecting = true;
      _status = 'Настройка шлюза…';
      _error = null;
    });
    try {
      final t = BleTransport(dev);
      var replyText = 'Нет ответа';
      final log = <String>[];
      final ok = await t.open(dev.platformName.isNotEmpty ? dev.platformName : '');
      if (ok) {
        final sub = t.data.listen((d) {
          log.add(String.fromCharCodes(d));
        });
        t.write(Uint8List.fromList('$cmd\r\n'.codeUnits));
        await Future.delayed(const Duration(milliseconds: 800));
        await sub.cancel();
        if (log.isNotEmpty) replyText = log.join().trim();
        await t.close();
      } else {
        replyText = 'Не удалось подключиться к шлюзу';
      }
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _status = 'Ответ шлюза: ${replyText.isEmpty ? '(пусто)' : replyText}';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$cmd → ${replyText.isEmpty ? '(пусто)' : replyText}')),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = 'Ошибка настройки шлюза: $e';
        });
      }
    }
  }

  Future<void> _ensurePermissions() async {
    // На Android 12+ нужны BLUETOOTH_SCAN/CONNECT, на старых — локация.
    if (await FlutterBluePlus.isSupported == false) {
      setState(() => _error = 'BLE не поддерживается на этом устройстве');
      return;
    }
    await FlutterBluePlus.adapterState
        .where((s) => s == BluetoothAdapterState.on)
        .first
        .timeout(const Duration(seconds: 10), onTimeout: () => BluetoothAdapterState.on)
        .catchError((_) {});
  }

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _error = null;
      _status = 'Поиск устройств…';
      _found = [];
    });
    try {
      await FlutterBluePlus.startScan(
          timeout: const Duration(seconds: 8), androidUsesFineLocation: false);
      if (!mounted) return;
      _scanSub = FlutterBluePlus.scanResults.listen((results) {
        if (!mounted) return;
        setState(() {
          _found = results
              .where((r) =>
                  r.advertisementData.advName.isNotEmpty ||
                  r.advertisementData.serviceUuids.isNotEmpty)
              .toList();
        });
      });
      // Подождать, пока скан сам завершится (те, кто отвечает) или закроется
      await FlutterBluePlus.isScanning.where((s) => s == false).first
          .timeout(const Duration(seconds: 15), onTimeout: () => false)
          .catchError((_) => false);
    } catch (e) {
      if (mounted) setState(() => _error = 'Ошибка сканирования: $e');
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _connect(BluetoothDevice dev) async {
    setState(() {
      _connecting = true;
      _error = null;
      _status = 'Подключение…';
    });
    try {
      final transport = BleTransport(dev);
      _lastTransport = transport;
      final device = MonoblockDevice(transport, bleMode: true);
      await device.open((dev.platformName.isNotEmpty ? dev.platformName : dev.remoteId.toString()));
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) =>
            HomeShell(controller: AppController(device, portName: dev.remoteId.toString())),
      ));
    } catch (e) {
      if (mounted) {
        setState(() {
          _connecting = false;
          _error = 'Ошибка подключения: $e';
        });
      }
      return;
    }
    if (mounted) setState(() => _connecting = false);
  }

  BleTransport? _lastTransport;

  Future<void> _copyLog() async {
    final sb = StringBuffer();
    for (final l in _diag) {
      sb.writeln(l);
    }
    if (_lastTransport != null) {
      sb.writeln('--- RX-байты последнего подключения ---');
      sb.write(_lastTransport!.diagnostics());
    }
    await Clipboard.setData(ClipboardData(text: sb.toString()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Лог скопирован в буфер обмена')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Моноблок через BLE (тест)')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _row('Статус', _connecting ? 'Подключение…' : (_error ?? _status)),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(_error!, style: TextStyle(color: AppColors.urgent)),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _scanning ? null : _scan,
              icon: const Icon(Icons.bluetooth_searching),
              label: Text(_scanning ? 'Поиск…' : 'Найти шлюз RS232GW'),
            ),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.copy, color: AppColors.neutral),
                title: const Text('Скопировать лог'),
                subtitle: const Text('Диагностику приёма — вставить в чат'),
                onTap: _copyLog,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _found.isEmpty
                  ? const Center(child: Text('Нажмите «Найти шлюз RS232GW»'))
                  : ListView.builder(
                      itemCount: _found.length,
                      itemBuilder: (ctx, i) {
                        final r = _found[i];
                        final name = r.advertisementData.advName.isNotEmpty
                            ? r.advertisementData.advName
                            : 'Устройство ${r.device.remoteId}';
                        return Card(
                          child: ListTile(
                            leading: const Icon(Icons.bluetooth),
                            title: Text(name),
                            subtitle: Text(
                              '${r.device.remoteId}\n'
                              'RSSI ${r.rssi} dBm · сервисы ${r.advertisementData.serviceUuids.length}',
                            ),
                            isThreeLine: true,
                            onTap: _connecting ? null : () => _connect(r.device),
                            trailing: PopupMenuButton<String>(
                              onSelected: (v) =>
                                  _menuAction(v, r.device),
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                    value: 'at38400', child: Text('Шлюз: скорость 38400')),
                                PopupMenuItem(
                                    value: 'at9600', child: Text('Шлюз: скорость 9600')),
                                PopupMenuItem(value: 'atq', child: Text('Шлюз: AT+UART?')),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: AppColors.neutral)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(value,
                textAlign: TextAlign.right,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        ],
      );
}