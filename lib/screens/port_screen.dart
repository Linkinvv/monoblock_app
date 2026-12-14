import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/monoblock/device.dart';
import '../core/monoblock/app_controller.dart';
import '../core/monoblock/transport.dart';
import '../core/monoblock/usb_transport.dart';
import '../theme.dart';
import 'home_shell.dart';
import 'ble_port_screen.dart';

/// Экран выбора USB-порта (STM32 0483:5740). При подключении читает УМ и
/// переходит в главное окно.
class PortScreen extends StatefulWidget {
  const PortScreen({super.key});

  @override
  State<PortScreen> createState() => _PortScreenState();
}

class _PortScreenState extends State<PortScreen> {
  final _usb = UsbTransport();
  List<UsbDeviceInfo> _devices = [];
  bool _scanning = false;
  String? _error;
  bool _connecting = false;
  StreamSubscription<String>? _usbSub;
  static const _bauds = [9600, 19200, 38400];
  int _baud = 9600;
  // Скрытая точка входа в BLE-режим: 5 быстрых нажатий на заголовок.
  int _titleTaps = 0;
  DateTime? _firstTap;

  @override
  void initState() {
    super.initState();
    _usbSub = _usb.usbEvents.listen((e) => _rescan());
    _loadBaud();
    _rescan();
  }

  Future<void> _loadBaud() async {
    final sp = await SharedPreferences.getInstance();
    final saved = sp.getInt('port_baud');
    var b = 9600;
    if (saved != null && _bauds.contains(saved)) b = saved;
    setState(() => _baud = b);
  }

  Future<void> _setBaud(int b) async {
    setState(() => _baud = b);
    final sp = await SharedPreferences.getInstance();
    await sp.setInt('port_baud', b);
  }

  @override
  void dispose() {
    _usbSub?.cancel();
    super.dispose();
  }

  Future<void> _rescan() async {
    setState(() => _scanning = true);
    final list = await UsbTransport.list();
    if (!mounted) return;
    setState(() {
      _devices = list;
      _scanning = false;
    });
  }

  Future<void> _connect(UsbDeviceInfo dev) async {
    setState(() {
      _connecting = true;
      _error = null;
    });
    try {
      final granted = await _usb.requestPermission(dev.name, baud: _baud);
      if (!granted) {
        setState(() {
          _connecting = false;
          _error = 'Разрешение на USB не получено';
        });
        return;
      }
      final device = MonoblockDevice(_usb);
      await device.open(dev.name, baud: _baud);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => HomeShell(controller: AppController(device, portName: dev.name, baud: _baud)),
      ));
      // Вернулись из главного окна (например, «Отключиться») — обновить список
      // устройств, чтобы можно было подключиться вновь.
      if (mounted) {
        setState(() => _connecting = false);
        await _rescan();
      }
    } catch (e) {
      setState(() {
        _connecting = false;
        _error = 'Ошибка подключения: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: InkWell(
          onTap: _onTitleTap,
          child: const Text('Моноблок КСЛ СМ3 Eth-Lite'),
        ),
      ),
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
                    _row('Статус', _connecting
                        ? 'Подключение…'
                        : (_error ?? (_scanning ? 'Поиск…' : 'Ожидание устройства'))),
                    if (_error != null) ...[
                      const SizedBox(height: 8),
                      Text(_error!,
                          style:
                              TextStyle(color: AppColors.urgent)),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    const Icon(Icons.speed, color: AppColors.neutral),
                    const SizedBox(width: 10),
                    const Text('Скорость порта'),
                    const Spacer(),
                    DropdownButton<int>(
                      value: _baud,
                      items: [
                        for (final b in _bauds)
                          DropdownMenuItem(value: b, child: Text('$b')),
                      ],
                      onChanged: (v) {
                        if (v != null) _setBaud(v);
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: ListTile(
                leading: const Icon(Icons.bug_report, color: AppColors.neutral),
                title: const Text('Отправить лог'),
                subtitle: const Text('Диагностика подключения (USB-мост)'),
                trailing: const Icon(Icons.share),
                onTap: () => _sendLog(),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _devices.isEmpty
                  ? const Center(
                      child: Text('USB-устройство не найдено.\n'
                          'Подключите моноблок по USB-OTG кабелю.'))
                  : ListView.builder(
                      itemCount: _devices.length,
                      itemBuilder: (ctx, i) {
                        final d = _devices[i];
                        return Card(
                          child: ListTile(
                            leading: const Icon(Icons.usb),
                            title: Text(d.product.isNotEmpty
                                ? d.product
                                : 'USB-устройство'),
                            subtitle: Text(
                                '${d.manufacturer} · ${_hex(d.vid)}:${_hex(d.pid)}\n${d.name}'),
                            isThreeLine: true,
                            trailing: _connecting
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.chevron_right),
                            onTap: _connecting ? null : () => _connect(d),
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

  String _hex(int v) => v.toRadixString(16).padLeft(4, '0').toUpperCase();

  /// Отправить собранный лог моста через системное меню «Поделиться».
  Future<void> _sendLog() async {
    await _usb.shareLog();
  }

  /// Скрытая точка входа в BLE-режим: 5 нажатий на заголовок в течение 3 с.
  Future<void> _onTitleTap() async {
    final now = DateTime.now();
    if (_firstTap == null ||
        now.difference(_firstTap!) > const Duration(seconds: 3)) {
      _firstTap = now;
      _titleTaps = 1;
    } else {
      _titleTaps++;
    }
    if (_titleTaps < 5) return;
    _firstTap = null;
    _titleTaps = 0;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const BlePortScreen()),
    );
  }
}