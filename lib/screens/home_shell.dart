import 'package:flutter/material.dart';

import '../core/monoblock/app_controller.dart';
import '../core/monoblock/lb.dart';
import 'network_screen.dart';
import 'params_screen.dart';
import 'links_screen.dart';
import 'status_screen.dart';
import 'lb_screen.dart';

/// Главная оболочка после подключения: боковое меню (Записать / Отключиться),
/// вкладки Сеть / Параметры / Связи / Статус / ЛБ и глобальные прогресс-бары
/// чтения/записи. Ключ живёт во вкладке «Параметры».
class HomeShell extends StatefulWidget {
  final AppController controller;
  const HomeShell({super.key, required this.controller});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  late final List<_Dest> _dests = const [
    _Dest(Icons.router, 'Сеть'),
    _Dest(Icons.tune, 'Параметры'),
    _Dest(Icons.link, 'Связи'),
    _Dest(Icons.speed, 'Статус'),
    _Dest(Icons.memory, 'ЛБ'),
  ];

  @override
  void initState() {
    super.initState();
    widget.controller.loadAll();
  }

  void _disconnect() {
    final c = widget.controller;
    c.clearFields(); // очистить все поля формы
    // Корректно освободить устройство: закрыть транспорт и отписаться/закрыть
    // стрим. Если звать только close(), старый MonoblockDevice продолжит слушать
    // общий _data (broadcast) и конфликтовать со следующим подключением —
    // из-за этого после «Отключиться → подключиться заново» не читалась запись.
    c.device.dispose();
    // Вернуться к самому первому экрану (PortScreen с выбором USB), даже если
    // между ним и HomeShell есть промежуточные маршруты.
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final um = c.device.um;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final pages = <Widget>[
          NetworkScreen(c: c),
          ParamsScreen(c: c),
          LinksScreen(c: c),
          StatusScreen(device: c.device),
          LbScreen(controller: LbController(c.device)),
        ];
        return Scaffold(
          appBar: AppBar(
            title: Text('Моноблок · УМ ${um ?? '?'}'),
          ),
          drawer: Drawer(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                const DrawerHeader(
                  decoration: BoxDecoration(color: Color(0xFF1B202A)),
                  child: Text('Моноблок',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                ),
                ListTile(
                  leading: const Icon(Icons.save),
                  title: const Text('Записать настройки'),
                  enabled: !c.busy && !c.loading,
                  trailing: c.busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : null,
                  onTap: () async {
                    await c.saveAll();
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text(c.error ?? 'Настройки записаны')));
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.power_settings_new),
                  title: const Text('Отключиться'),
                  onTap: () => _disconnect(),
                ),
              ],
            ),
          ),
          body: IndexedStack(index: _index, children: pages),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            destinations: [
              for (final d in _dests)
                NavigationDestination(icon: Icon(d.icon), label: d.label),
            ],
          ),
          // Прогресс-бар во время чтения/записи/перезагрузки
          floatingActionButton: (c.loading || c.busy)
              ? FloatingActionButton.extended(
                  onPressed: null,
                  icon: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${c.progressDone}/${c.progressTotal}',
                          style: const TextStyle(fontSize: 12)),
                      SizedBox(
                        width: 110,
                        child: LinearProgressIndicator(
                          value: c.progressTotal == 0
                              ? 0
                              : c.progressDone / c.progressTotal,
                          backgroundColor: Colors.black26,
                        ),
                      ),
                    ],
                  ),
                  label: Text(c.progressLabel),
                )
              : null,
        );
      },
    );
  }
}

class _Dest {
  final IconData icon;
  final String label;
  const _Dest(this.icon, this.label);
}