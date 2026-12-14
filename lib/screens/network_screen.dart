import 'package:flutter/material.dart';

import '../core/monoblock/app_controller.dart';
import '../theme.dart';

/// Экран Сеть: IP, маска, шлюз, порты данных/голоса — через AppController.
class NetworkScreen extends StatelessWidget {
  final AppController c;
  const NetworkScreen({super.key, required this.c});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        if (c.loading) return const Center(child: CircularProgressIndicator());
        // Тип соединения: 0=DHCP, 1=Static, 2=PPPoE.
        // IP/маска/шлюз редактируются только в Static (при DHCP/PPPoE моноблок
        // их не использует, но записываются прочитанные значения), порты —
        // всегда, логин/пароль PPPoE — только для PPPoE.
        final dhcp = c.connMode == 0;
        final pppoe = c.connMode == 2;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (c.error != null) _err(c.error!),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Тип соединения',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(
                            value: 0, label: Text('DHCP'), icon: Icon(Icons.dns)),
                        ButtonSegment(
                            value: 1,
                            label: Text('Static'),
                            icon: Icon(Icons.edit)),
                        ButtonSegment(
                            value: 2,
                            label: Text('PPPoE'),
                            icon: Icon(Icons.link)),
                      ],
                      selected: {c.connMode},
                      onSelectionChanged: (s) => c.setConnMode(s.first),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _field('IP узла', c.ipCtrl, enabled: !dhcp && !pppoe),
            _field('Маска подсети', c.maskCtrl, enabled: !dhcp && !pppoe),
            _field('Шлюз', c.gwCtrl, enabled: !dhcp && !pppoe),
            if (pppoe) ...[
              _field('Логин PPPoE', c.loginCtrl, numeric: false),
              _field('Пароль PPPoE', c.passCtrl, numeric: false),
            ],
            _numField('Порт данных (5001–64000)', c.portDataCtrl),
            _numField('Порт голоса (5001–64000)', c.portVoiceCtrl),
            const SizedBox(height: 8),
            Text('Сохраняется из бокового меню → Записать настройки',
                style: TextStyle(color: AppColors.neutral, fontSize: 12)),
          ],
        );
      },
    );
  }

  Widget _err(String msg) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Text(msg, style: TextStyle(color: AppColors.urgent)),
        ),
      );

  Widget _field(String label, TextEditingController ctrl,
      {bool enabled = true, bool numeric = true}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: ctrl,
        enabled: enabled,
        keyboardType: numeric ? TextInputType.number : TextInputType.text,
        decoration: InputDecoration(labelText: label),
      ),
    );
  }

  Widget _numField(String label, TextEditingController ctrl,
      {bool enabled = true}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: ctrl,
        enabled: enabled,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: label),
      ),
    );
  }
}