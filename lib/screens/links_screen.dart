import 'package:flutter/material.dart';

import '../core/monoblock/app_controller.dart';
import '../theme.dart';

/// Экран Связи: список 16 связей (n, IP, УМ, слот, порты). На вертикальном
/// экране поля переносятся по вертикали (Wrap), чтобы не вылезать за края.
class LinksScreen extends StatelessWidget {
  final AppController c;
  const LinksScreen({super.key, required this.c});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        if (c.loading) return const Center(child: CircularProgressIndicator());
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (c.error != null)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(c.error!,
                      style: TextStyle(color: AppColors.urgent)),
                ),
              ),
            for (var i = 0; i < 16; i++) _linkCard(i),
            const SizedBox(height: 8),
            Text('Сохраняется из бокового меню → Записать настройки',
                style: TextStyle(color: AppColors.neutral, fontSize: 12)),
          ],
        );
      },
    );
  }

  Widget _linkCard(int i) {
    final l = c.links[i];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Switch(
                  value: l.active,
                  onChanged: (v) => c.setLinkActive(i + 1, v),
                ),
                Text('№${i + 1}',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                if (!l.active)
                  Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text('не заполнена',
                        style: TextStyle(color: AppColors.neutral)),
                  ),
              ],
            ),
            if (l.active) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _ip(l.ip),
                  _num('УМ', l.um, w: 56),
                  _num('Слот', l.slotText, w: 56),
                  _num('ПД', l.pd, w: 112),
                  _num('ПВ', l.pv, w: 112),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _ip(TextEditingController c) => SizedBox(
        width: 130,
        child: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'IP', isDense: true),
          style: const TextStyle(fontSize: 13),
        ),
      );

  Widget _num(String label, TextEditingController c, {double w = 56}) => SizedBox(
        width: w,
        child: TextField(
          controller: c,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: label, isDense: true),
          style: const TextStyle(fontSize: 13),
        ),
      );
}