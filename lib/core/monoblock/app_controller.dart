import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import 'device.dart';
import 'key_fp.dart';
import 'usb_transport.dart';
import 'write.dart';

/// Единый контроллер состояния моноблока: читает всё с прогрессом, держит
/// редактируемые поля и пишет всё с прогрессом. Обеспечивает общую кнопку
/// «Записать» в боковом меню и прогресс-бары чтения/записи.
class AppController extends ChangeNotifier {
  final MonoblockDevice device;
  final String? portName;
  final int baud;

  AppController(this.device, {this.portName, this.baud = 9600});

  // ── сеть ──
  final ipCtrl = TextEditingController();
  final maskCtrl = TextEditingController();
  final gwCtrl = TextEditingController();
  final portDataCtrl = TextEditingController();
  final portVoiceCtrl = TextEditingController();
  final loginCtrl = TextEditingController(); // логин PPPoE
  final passCtrl = TextEditingController(); // пароль PPPoE
  int connMode = 1; // тип соединения: 0=DHCP, 1=Static, 2=PPPoE
  int get portData => int.tryParse(portDataCtrl.text) ?? 0;
  int get portVoice => int.tryParse(portVoiceCtrl.text) ?? 0;

  /// Выбрать тип соединения с перерисовкой.
  void setConnMode(int m) {
    if (m < 0 || m > 2) return;
    connMode = m;
    notifyListeners();
  }

  // ── связи ──
  final List<_LinkDraft> links = List.generate(16, (_) => _LinkDraft());

  // ── параметры ──
  int soundSens = 3;
  int volume = 10;
  int autodog = 10;
  int restartWait = 0;
  int keepalive = 60;
  int maxRetries = 5;
  int ackTimeout = 10;

  // ── ключ ──
  final keyText = TextEditingController(); // скрыт точками
  bool keyPresent = false;
  Uint8List? keyBlob; // 9 байт отпечатка, прочитанного с устройства (для сохранения без пересчёта)

  // ── состояние операций ──
  bool loading = true;
  bool busy = false;
  String? error;
  bool showProgress = false;
  int progressDone = 0;
  int progressTotal = 0;
  String progressLabel = '';

  @override
  void dispose() {
    keyText.dispose();
    ipCtrl.dispose();
    maskCtrl.dispose();
    gwCtrl.dispose();
    portDataCtrl.dispose();
    portVoiceCtrl.dispose();
    loginCtrl.dispose();
    passCtrl.dispose();
    for (final l in links) {
      l.ip.dispose();
      l.um.dispose();
      l.slotText.dispose();
      l.pd.dispose();
      l.pv.dispose();
    }
    super.dispose();
  }

  Future<void> loadAll() async {
    loading = true;
    error = null;
    showProgress = true;
    progressDone = 0;
    progressTotal = 21;
    progressLabel = 'Чтение…';
    notifyListeners();
    try {
      final all = await device.readAll(onProgress: (d, t) {
        progressDone = d;
        progressTotal = t;
        notifyListeners();
      });
      ipCtrl.text = (all['network'] as NetworkConfig).ip;
      maskCtrl.text = (all['network'] as NetworkConfig).mask;
      gwCtrl.text = (all['network'] as NetworkConfig).gw;
      portDataCtrl.text = (all['network'] as NetworkConfig).portData > 0
          ? '${(all['network'] as NetworkConfig).portData}'
          : '';
      portVoiceCtrl.text = (all['network'] as NetworkConfig).portVoice > 0
          ? '${(all['network'] as NetworkConfig).portVoice}'
          : '';
      loginCtrl.text = (all['login'] as String?) ?? '';
      passCtrl.text = (all['password'] as String?) ?? '';
      // Тип соединения (0=DHCP, 1=Static, 2=PPPoE) — из статуса 0E 05.
      try {
        final st = await device.readStatus();
        if (st.error.isEmpty) connMode = st.connTypeCode.clamp(0, 2);
      } catch (_) {}
      final map = all['links'] as Map<int, LinkConfig>;
      for (var n = 0; n < 16; n++) {
        links[n].active = (map[n + 1]?.active ?? false);
        links[n].ip.text = (map[n + 1]?.ip ?? '');
        // Для активной связи показываем число (включая 0); для неактивной — пусто.
        final lc = map[n + 1];
        links[n].um.text = lc != null && lc.active ? '${lc.um}' : '';
        links[n].slotText.text = lc != null && lc.active ? '${lc.slot}' : '';
        links[n].pd.text = lc != null && lc.active ? '${lc.portData}' : '';
        links[n].pv.text = lc != null && lc.active ? '${lc.portVoice}' : '';
      }
      final p = all['params'] as Map<String, dynamic>;
      soundSens = (p['sound_sens'] as int?) ?? soundSens;
      volume = (p['volume'] as int?) ?? volume;
      autodog = (p['autodog'] as int?) ?? autodog;
      restartWait = (p['restart_wait'] as int?) ?? restartWait;
      keepalive = (p['keepalive'] as int?) ?? keepalive;
      maxRetries = (p['max_retries'] as int?) ?? maxRetries;
      ackTimeout = (p['ack_timeout'] as int?) ?? ackTimeout;
      final key = all['key'] as ({bool present, String? blob});
      keyPresent = key.present;
      keyBlob = key.present && key.blob != null && key.blob!.isNotEmpty
          ? Uint8List.fromList(_hex2bytes(key.blob!))
          : null;
      keyText.text = key.present ? keyMask : '';
      loading = false;
      showProgress = false;
      notifyListeners();
    } catch (e) {
      error = '$e';
      loading = false;
      showProgress = false;
      notifyListeners();
    }
  }

  /// Записать все изменённые/активные поля. Прогресс через onProgress.
  Future<void> saveAll() async {
    busy = true;
    error = null;
    showProgress = true;
    progressDone = 0;
    progressTotal = 39;
    progressLabel = 'Запись…';
    notifyListeners();
    try {
      await WriteSession(device).writeAll(
        // IP/маска/шлюз пишем всегда тем, что прочитано/введено: моноблок их сам
        // не использует при DHCP/PPPoE, но запись нулей затирала бы конфигурацию.
        network: NetworkConfig(
            ip: ipCtrl.text.trim(),
            mask: maskCtrl.text.trim(),
            gw: gwCtrl.text.trim(),
            portData: portData,
            portVoice: portVoice),
        connType: connMode,
        login: loginCtrl.text.trim(),
        password: passCtrl.text.trim(),
        links: [
          for (final l in links)
            (
              n: links.indexOf(l) + 1,
              ip: l.active && l.ip.text.trim().isNotEmpty ? l.ip.text.trim() : null,
              um: l.active ? (int.tryParse(l.um.text) ?? 0) : 0,
              slot: l.active ? (int.tryParse(l.slotText.text) ?? 0) : 0,
              pd: l.active ? (int.tryParse(l.pd.text) ?? 0) : 0,
              pv: l.active ? (int.tryParse(l.pv.text) ?? 0) : 0,
              clear: !l.active,
            ),
        ],
        params: {
          'sound_sens': soundSens,
          'volume': volume,
          'autodog': autodog,
          'restart_wait': restartWait,
          'keepalive': keepalive,
          'max_retries': maxRetries,
          'ack_timeout': ackTimeout,
        },
        blob9: _keyBlobToWrite(),
        onProgress: (d, t) {
          progressDone = d;
          progressTotal = t;
          notifyListeners();
        },
      );
      // После записи: отключиться, пауза 6с (моноблок перезагружается),
      // подключиться вновь и перечитать настройки.
      progressLabel = 'Перезагрузка…';
      notifyListeners();
      await device.close();
      await Future.delayed(const Duration(seconds: 10));
      progressLabel = 'Перечитывание…';
      notifyListeners();
      // После перезаписи моноблок перезагружается и на время отпадает от USB —
      // повторяем открытие порта, пока устройство не вернётся.
      if (portName != null) {
        // После перезагрузки Android может «забыть» USB-разрешение — запросить
        // его заново, иначе open вернёт false.
        if (device.transport is UsbTransport) {
          await (device.transport as UsbTransport)
              .requestPermission(portName!, baud: baud);
        }
        Object? lastErr;
        for (var attempt = 0; attempt < 6; attempt++) {
          try {
            await device.open(portName!, baud: baud);
            lastErr = null;
            break;
          } catch (e) {
            lastErr = e;
            await Future.delayed(const Duration(seconds: 3));
          }
        }
        if (lastErr != null) throw lastErr!;
      }
      showProgress = false;
      notifyListeners();
      await loadAll();
    } catch (e) {
      error = '$e';
      showProgress = false;
      notifyListeners();
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> disconnect() => device.close();

  /// Маркер-«маска» установленного ключа (8 точек).
  static const keyMask = '••••••••';

  /// Поле ключа не изменено пользователем (показывает маску установленного).
  bool get keyUnchanged => keyPresent && keyText.text == keyMask;

  static List<int> _hex2bytes(String hexStr) {
    final s = hexStr.replaceAll(RegExp(r'\s+'), '');
    final out = <int>[];
    for (var i = 0; i + 1 < s.length; i += 2) {
      out.add(int.parse(s.substring(i, i + 2), radix: 16));
    }
    return out;
  }

  /// Отпечаток, который писать при записи: если пользователь не трогал поле
  /// (оно выглядит как маска установленного ключа) — сохраняем текущий
  /// отпечаток с устройства; иначе считаем отпечаток введённого ключа
  /// (пустое поле = стереть ключ).
  Uint8List _keyBlobToWrite() {
    if (keyUnchanged && keyBlob != null) {
      return keyBlob!;
    }
    return fingerprintFrame(keyText.text.trim());
  }

  /// Очистить все поля формы.
  void clearFields() {
    ipCtrl.clear();
    maskCtrl.clear();
    gwCtrl.clear();
    portDataCtrl.clear();
    portVoiceCtrl.clear();
    loginCtrl.clear();
    passCtrl.clear();
    keyText.clear();
    keyPresent = false;
    keyBlob = null;
    for (final l in links) {
      l.active = false;
      l.ip.clear();
      l.um.clear();
      l.slotText.clear();
      l.pd.clear();
      l.pv.clear();
    }
    error = null;
  }

  /// Включить/выключить связь n (1..16) с перерисовкой.
  void setLinkActive(int n, bool v) {
    if (n < 1 || n > 16) return;
    links[n - 1].active = v;
    notifyListeners();
  }
}

/// Черновик одной связи (поля — отдельные контроллеры).
class _LinkDraft {
  bool active = false;
  final TextEditingController ip = TextEditingController();
  final TextEditingController um = TextEditingController();
  final TextEditingController slotText = TextEditingController();
  final TextEditingController pd = TextEditingController();
  final TextEditingController pv = TextEditingController();
}