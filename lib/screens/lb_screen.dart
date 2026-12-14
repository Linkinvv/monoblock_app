import 'package:flutter/material.dart';

import '../core/monoblock/lb.dart';
import '../theme.dart';

/// Панель ЛБ: сетка 31 ячейки (зелёный — на связи, красный — неисправна),
/// кнопка обновления и исключения неисправных. ЛБ опрашивается ТОЛЬКО по
/// команде пользователя (кнопка «Обновить»), а не при открытии вкладки.
class LbScreen extends StatefulWidget {
  final LbController controller;
  const LbScreen({super.key, required this.controller});

  @override
  State<LbScreen> createState() => _LbScreenState();
}

class _LbScreenState extends State<LbScreen> {
  String? _error;
  LbState? _state;
  bool _busy = false;

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await widget.controller.read();
      if (!mounted) return;
      setState(() {
        _state = s;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$e';
      });
    }
  }

  Future<void> _exclude(int n) async {
    try {
      await widget.controller.exclude(n);
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = _state;
    if (st == null) {
      // нет данных — показываем только запуск по требованию
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_error!,
                    style: TextStyle(color: AppColors.urgent)),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy ? null : _load,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh),
              label: Text(_busy ? 'Опрос…' : 'Опрашивать ЛБ'),
            ),
          ],
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_error != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_error!, style: TextStyle(color: AppColors.urgent)),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var n = 1; n <= lbCount; n++)
              _Cell(
                n: n,
                status: st.reds.contains(n)
                    ? _CellStatus.excluded
                    : (st.cells.contains(n)
                        ? _CellStatus.online
                        : _CellStatus.off),
                onExclude: st.reds.contains(n) ? () => _exclude(n) : null,
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          children: [
            _Legend(color: AppColors.success, label: 'на связи'),
            _Legend(color: AppColors.urgent, label: 'неисправна (исключить)'),
            _Legend(color: AppColors.neutral, label: 'нет данных'),
          ],
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _busy ? null : _load,
          icon: _busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.refresh),
          label: Text(_busy ? 'Опрос…' : 'Обновить'),
        ),
      ],
    );
  }
}

enum _CellStatus { online, excluded, off }

class _Cell extends StatelessWidget {
  final int n;
  final _CellStatus status;
  final VoidCallback? onExclude;
  const _Cell({required this.n, required this.status, this.onExclude});

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      _CellStatus.online => AppColors.success,
      _CellStatus.excluded => AppColors.urgent,
      _CellStatus.off => AppColors.neutral,
    };
    final fill = switch (status) {
      _CellStatus.online => AppColors.success,
      _CellStatus.excluded => AppColors.urgent,
      _CellStatus.off => const Color(0xFF232A36),
    };
    final hint = switch (status) {
      _CellStatus.online => 'на связи',
      _CellStatus.excluded => 'неисправна — исключить',
      _CellStatus.off => 'нет данных',
    };
    return Tooltip(
      message: 'ЛБ$n ($hint)',
      child: InkWell(
        onTap: onExclude,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 44,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color, width: 1.5),
          ),
          child: Text('$n',
              style: TextStyle(
                  color: status == _CellStatus.off
                      ? AppColors.neutral
                      : Colors.white,
                  fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  final Color color;
  final String label;
  const _Legend({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 13)),
      ],
    );
  }
}