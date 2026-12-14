import 'package:flutter/material.dart';

import '../core/monoblock/device.dart';
import '../theme.dart';

/// Экран Статус: чтение состояния сети (подзапись 0E 05).
class StatusScreen extends StatefulWidget {
  final MonoblockDevice device;
  const StatusScreen({super.key, required this.device});

  @override
  State<StatusScreen> createState() => _StatusScreenState();
}

class _StatusScreenState extends State<StatusScreen> {
  bool _loading = true;
  String? _error;
  StatusInfo? _info;
  Map<String, int?> _traffic = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await widget.device.readStatus();
      final traffic = await widget.device.readTraffic();
      setState(() {
        _info = info;
        _traffic = traffic;
        _loading = false;
      });
    } catch (e) {
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  String _bytes(int? v) => v == null ? '—' : '$v';

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 140,
                child: Text(label, style: TextStyle(color: AppColors.neutral))),
            Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w500))),
          ],
        ),
      );

  /// Строка «Состояние» — крупным и контрастным, чтобы читалась на тёмной теме.
  Widget _rowState(String value) {
    final on = value.contains('СВЯЗЬ');
    final color = on ? const Color(0xFF2E9E5B) : const Color(0xFFF5A524);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          const SizedBox(
              width: 140,
              child: Text('Состояние', style: TextStyle(color: AppColors.neutral))),
          Expanded(
            child: Text(value,
                style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w800,
                    fontSize: 18)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final info = _info;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_error != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_error!,
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      backgroundColor: Color(0xC0E5484D))),
            ),
          ),
        if (info != null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                _row('MAC', info.mac),
                _rowState(info.connState),
                _row('Тип', info.connType),
                _row('Порт данных', info.portData.toString()),
                _row('Порт голоса', info.portVoice.toString()),
                _row('IP', info.ip),
                _row('Маска', info.mask),
                _row('Шлюз', info.gateway),
                _row('IP DHCP', info.dhcpIp),
                _row('DNS', info.dns),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                _row('Передано данных', _bytes(_traffic['tx_data'])),
                _row('Принято данных', _bytes(_traffic['rx_data'])),
                _row('Передано голоса', _bytes(_traffic['tx_voice'])),
                _row('Принято голоса', _bytes(_traffic['rx_voice'])),
              ]),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh),
            label: const Text('Обновить'),
          ),
        ],
      ],
    );
  }
}