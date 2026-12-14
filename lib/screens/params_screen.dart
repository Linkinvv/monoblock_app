import 'package:flutter/material.dart';

import '../core/monoblock/app_controller.dart';
import '../theme.dart';

/// Экран Параметры: чувствительность, громкость, AutoDog, ожидание соединения,
/// интервал оповещения, повторы, ожидание подтверждения + ключ сети.
/// Действия по кнопкам изменили значения → обновляет AppController; сохраняются
/// общим действием «Записать настройки» из бокового меню.
class ParamsScreen extends StatelessWidget {
  final AppController c;
  const ParamsScreen({super.key, required this.c});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        if (c.loading) return const Center(child: CircularProgressIndicator());
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (c.error != null) _err(c.error!),
            _slider('Чувствительность', 1, 16, c.soundSens,
                (v) => c.soundSens = v),
            _slider('Громкость', 1, 16, c.volume, (v) => c.volume = v),
            _spin('AutoDog', 1, 255, c.autodog, (v) => c.autodog = v),
            _spin('Ожидание соединения', 0, 127, c.restartWait,
                (v) => c.restartWait = v),
            _spin('Интервал оповещения', 20, 180, c.keepalive,
                (v) => c.keepalive = v),
            _spin('Повторы', 1, 20, c.maxRetries, (v) => c.maxRetries = v),
            _spin('Ожидание подтверждения', 1, 20, c.ackTimeout,
                (v) => c.ackTimeout = v),
            _keyCard(),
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

  Widget _keyCard() {
    // поле подсвечено жёлтым, пока в нём есть «ключ» (маска установленного
    // или введённый/заменяемый текст); при пустом поле подсветки нет
    final highlighted = c.keyPresent && c.keyText.text.isNotEmpty;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(c.keyPresent ? 'Ключ установлен' : 'Ключ не установлен',
                style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: c.keyPresent ? AppColors.success : AppColors.warning)),
            const SizedBox(height: 8),
            TextField(
              controller: c.keyText,
              obscureText: true,
              maxLength: 8,
              decoration: InputDecoration(
                counterText: '',
                // при установленном ключе — жёлтая подсветка; иначе нейтральное пустое поле
                filled: true,
                fillColor: highlighted ? const Color(0x33FFEB3B) : null,
                // без подсказок/лейбла: поле либо с маской, либо пустое
              ),
            ),
            const SizedBox(height: 8),
            Text(
              c.keyUnchanged
                  ? 'Ключ установлен и скрыт точками. Чтобы заменить — введите новый.\n'
                      'Чтобы стереть ключ — очистите поле.'
                  : c.keyPresent
                      ? 'Новый ключ будет записан вместо текущего.'
                      : '',
            ),
          ],
        ),
      ),
    );
  }

  Widget _slider(String label, int min, int max, int value,
      ValueChanged<int> onChanged) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(label)),
                Text('$value',
                    style:
                        const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
              ],
            ),
            Slider(
              value: value.toDouble(),
              min: min.toDouble(),
              max: max.toDouble(),
              divisions: max - min,
              label: '$value',
              onChanged: (v) => onChanged(v.round()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _spin(String label, int min, int max, int value,
      ValueChanged<int> onChange) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Row(
          children: [
            Expanded(child: Text(label)),
            IconButton(
              icon: const Icon(Icons.remove_circle_outline),
              onPressed: value > min ? () => onChange(value - 1) : null,
            ),
            Text('$value',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            IconButton(
              icon: const Icon(Icons.add_circle_outline),
              onPressed: value < max ? () => onChange(value + 1) : null,
            ),
          ],
        ),
      ),
    );
  }
}