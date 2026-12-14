import 'dart:async';
import 'dart:typed_data';

import 'protocol.dart';
import 'session.dart';
import 'transport.dart';
import 'key_fp.dart';

/// РЎРµС‚РµРІР°СЏ РєРѕРЅС„РёРіСѓСЂР°С†РёСЏ РјРѕРЅРѕР±Р»РѕРєР° (РґРµРєРѕСЂРёСЂРѕРІР°РЅРЅР°СЏ Р·Р°РїРёСЃСЊ 0x00:0x02).
class NetworkConfig {
  String ip;
  String mask;
  String gw;
  int portData;
  int portVoice;

  NetworkConfig({
    required this.ip,
    required this.mask,
    required this.gw,
    required this.portData,
    required this.portVoice,
  });

  factory NetworkConfig.decode(List<int> body40) {
    final n = NetRecord.decode(body40);
    return NetworkConfig(
        ip: n.ip, mask: n.mask, gw: n.gw, portData: n.portData, portVoice: n.portVoice);
  }

  NetworkConfig copy() => NetworkConfig(
      ip: ip, mask: mask, gw: gw, portData: portData, portVoice: portVoice);
}

/// РћРґРЅР° СЃРІСЏР·СЊ.
class LinkConfig {
  bool active;
  int um;
  int slot;
  String ip;
  int portData;
  int portVoice;

  LinkConfig({
    required this.active,
    required this.um,
    required this.slot,
    required this.ip,
    required this.portData,
    required this.portVoice,
  });
}

/// РЎС‚Р°С‚СѓСЃ СЃРµС‚Рё (РѕС‚РІРµС‚ РЅР° РїРѕРґР·Р°РїРёСЃСЊ 0E 05).
class StatusInfo {
final String mac;
  final String connState;
  final String connType;
  final int connTypeCode; // 0=DHCP, 1=Static, 2=PPPoE
  final int portData;
  final int portVoice;
  final String ip;
  final String mask;
  final String gateway;
  final String dhcpIp;
  final String dns;
  final String error;

  StatusInfo({
    required this.mac,
    required this.connState,
    required this.connType,
    required this.connTypeCode,
    required this.portData,
    required this.portVoice,
    required this.ip,
    required this.mask,
    required this.gateway,
    required this.dhcpIp,
    required this.dns,
    required this.error,
  });

  static const _states = {0: 'НЕТ СВЯЗИ', 1: 'СОЕДИНЕНИЕ', 2: 'РАЗРЫВ', 3: 'ЕСТЬ СВЯЗЬ'};
  static const _types = {0: 'DHCP', 1: 'Static', 2: 'PPPoE'};

  static StatusInfo fromFrame(Uint8List pkt) {
    final idx = indexOfSeq(pkt, [0x0E, 0x05]);
    if (idx < 0) {
      return _err('нет подзаписи 0E 05');
    }
    final data = slice(pkt, idx + 2);
    final dec = unpack6(data);
    if (dec.length < 33) return _err('короткий ответ');
    return StatusInfo(
      mac: [for (var i = 0; i < 6; i++) dec[i].toRadixString(16).padLeft(2, '0').toUpperCase()]
          .join(':'),
connState: _states[dec[6]] ?? '?',
      connType: _types[dec[7]] ?? '?',
      connTypeCode: dec[7],
      portData: (dec[8] << 8) | dec[9],
      portVoice: (dec[10] << 8) | dec[11],
      ip: _dotted(dec, 12),
      mask: _dotted(dec, 16),
      gateway: _dotted(dec, 20),
      dhcpIp: _dotted(dec, 25),
      dns: _dotted(dec, 29),
      error: '',
    );
  }

static StatusInfo _err(String e) => StatusInfo(
      mac: '', connState: '', connType: '',
      connTypeCode: 0,
      portData: 0, portVoice: 0, ip: '', mask: '', gateway: '',
      dhcpIp: '', dns: '', error: e);

  static String _dotted(List<int> d, int off) =>
      '${d[off]}.${d[off + 1]}.${d[off + 2]}.${d[off + 3]}';
}

/// РџРѕРёСЃРє РїРѕРґРїРѕСЃР»РµРґРѕРІР°С‚РµР»СЊРЅРѕСЃС‚Рё РІ СЃРїРёСЃРєРµ Р±Р°Р№С‚.
int indexOfSeq(List<int> haystack, List<int> needle, [int start = 0]) {
  for (var i = start; i + needle.length <= haystack.length; i++) {
    var ok = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        ok = false;
        break;
      }
    }
    if (ok) return i;
  }
  return -1;
}

/// Р’С‹СЃРѕРєРѕСѓСЂРѕРІРЅРµРІРѕРµ СѓСЃС‚СЂРѕР№СЃС‚РІРѕ РїРѕРІРµСЂС… С‚СЂР°РЅСЃРїРѕСЂС‚Р°.
class MonoblockDevice {
  final MonoblockTransport transport;
  final FrameParser _parser = FrameParser();
  final _incoming = StreamController<Uint8List>.broadcast();
  StreamSubscription<Uint8List>? _sub;

int? um;
  int? slot;
  List<int> dst = <int>[];
  List<int> src = <int>[];
  int _seq = 0x81;

  /// BLE-режим: более длинные тайминги ожидания (запросы через шлюз RS232GW
  /// фрагментируются на несколько notify) и строгий выбор каталогового кадра
  /// `f[3]==0x2F`. Дефолт false — путь USB остаётся без изменений.
  final bool bleMode;

  MonoblockDevice(this.transport, {this.bleMode = false}) {
    _sub = transport.data.listen((chunk) {
      for (final f in _parser.add(chunk)) {
        _incoming.add(f);
      }
    });
  }

  bool get connected => um != null;
  void dispose() {
    _sub?.cancel();
    _incoming.close();
  }

  int _nextSeq() {
    _seq = _seq >= 0xFE ? 0x81 : _seq + 1;
    return _seq;
  }

/// РћС‚РєСЂС‹С‚СЊ РїРѕСЂС‚ Рё РїСЂРѕС‡РёС‚Р°С‚СЊ РєР°С‚Р°Р»РѕРі (РЈРњ/СЃР»РѕС‚). Р’РѕР·РІСЂР°С‰Р°РµС‚ (um, slot).
  Future<(int, int)> open(String name, {int baud = 9600}) async {
    final ok = await transport.open(name, baud: baud);
    if (!ok) throw Exception('не удалось открыть порт');
    _parser.reset();
    final answers = <Uint8List>[];
    final completer = Completer<void>();
    final sub = _incoming.stream.listen((f) {
      answers.add(f);
      transport.write(makeAck(f[1], f[2]));
    });
transport.write(catalogRequest);
    if (bleMode) {
      // По BLE через шлюз каталог фрагментируется на несколько notify — ждём
      // дольше и до двух «молчаний», как в KLSH proj 2 (там до 3×800 мс).
      var got = false;
      for (var a = 0; a < 2 && !got; a++) {
        await Future.delayed(const Duration(milliseconds: 900));
        got = answers.any((f) => f.length >= 6 && f[1] == 0x78 && f[3] == 0x2F);
      }
      sub.cancel();
      if (!got) throw Exception('устройство не отвечает на запрос каталога');
    } else {
      await Future.delayed(const Duration(milliseconds: 900));
      sub.cancel();
      if (answers.isEmpty) throw Exception('устройство не отвечает на запрос каталога');
    }
    Uint8List? cat;
    int b3 = 0, b4 = 0;
    for (final f in answers) {
      // Только каталоговый кадр (оп 0x2F) даёт верный адрес; в ответе могут
      // идти и другие ff78 (ack/кадры с оп 0x11), их брать нельзя.
      if (f.length >= 6 &&
          f[1] == 0x78 &&
          (bleMode ? f[3] == 0x2F : true)) {
        b3 = f[4];
        b4 = f[5];
        cat = f;
      }
    }
    if (cat == null) throw Exception('нет кадра каталога');
    um = (b3 << 2) | (b4 >> 4);
    slot = b4 & 0xF;
    dst = [b3, ((b4 & 0xF0) | ((b4 & 0x0F) + 1)) & 0xFF];
    src = [b3, b4];
    return (um!, slot!);
  }

/// Р—Р°РїРёСЃР°С‚СЊ РєР°РґСЂ Рё СЃРѕР±СЂР°С‚СЊ РєР°РґСЂС‹-РѕС‚РІРµС‚С‹ Р·Р° РѕРєРЅРѕ, РїРѕРґС‚РІРµСЂР¶РґР°СЏ РёС….
  Future<List<Uint8List>> xfer(Uint8List frame,
      {Duration? window}) async {
    // Дефолт окна зависит от режима: USB 400 мс (прежнее поведение),
    // BLE 1000 мс (ответ через шлюз фрагментируется и идёт дольше).
    window ??= bleMode
        ? const Duration(milliseconds: 1000)
        : const Duration(milliseconds: 400);
    _parser.reset();
    final out = <Uint8List>[];
    final completer = Completer<void>();
    final sub = _incoming.stream.listen((f) {
      out.add(f);
      if (f[1] == 0x78 || f[1] == 0x6F || f[1] == 0x68) {
        transport.write(makeAck(f[1], f[2]));
      }
    });
    transport.write(frame);
    await Future.delayed(window);
    sub.cancel();
    return out;
  }

  /// РџСЂРѕС‡РёС‚Р°С‚СЊ РѕРґРЅСѓ Р·Р°РїРёСЃСЊ Р°СЃРёРЅС…СЂРѕРЅРЅРѕ Рё РІРµСЂРЅСѓС‚СЊ РєР°РґСЂ СЃ РЅСѓР¶РЅС‹Рј rid (РёР»Рё null).
  /// Р”РµР»Р°РµС‚ РґРѕ [attempts] РїРѕРїС‹С‚РѕРє (Р·Р°РїСЂРѕСЃ РёРЅРѕРіРґР° В«С‚РµСЂСЏРµС‚СЃСЏВ» вЂ” РєР°Рє РІ `read_own`
  /// СЌС‚Р°Р»РѕРЅР° monoblock_core.py) вЂ” СЌС‚Рѕ Р¶Рµ РѕРїРѕСЂР° РґР»СЏ В«РЅРµ С‡РёС‚Р°РµС‚СЃСЏ Р·Р°РїРёСЃСЊВ».
Future<Uint8List?> readRecord(List<int> recId,
      {Duration? window,
      int? attempts}) async {
    // Дефолты зависят от режима: USB 600 мс/2 попытки (прежнее поведение),
    // BLE 1000 мс/3 попытки (запросы через шлюз теряются чаще).
    window ??= bleMode
        ? const Duration(milliseconds: 1000)
        : const Duration(milliseconds: 600);
    attempts ??= bleMode ? 3 : 2;
    for (var a = 0; a < attempts; a++) {
      final frame = buildReadRecord(_nextSeq(), recId, dst, src);
      final pkts = await xfer(frame, window: window);
      for (final pkt in pkts) {
        if (pkt.length >= 12 && pkt[1] == 0x78 && _seqEq(pkt, 10, recId)) {
          // РћРўР›РђР”РљРђ: диагностика BLE — что реально пришло (в лог/console)
          if (bleMode) {
            print('RD ${hex(recId)} attempt=$a pkts=${pkts.length} '
                '${pkts.map((p) => 'len=${p.length}').join(',')}');
            print('RD OK ${hex(recId)} len=${pkt.length} ${hex(pkt)}');
          }
          return pkt;
        }
      }
    }
    return null;
  }

  static bool _seqEq(List<int> pkt, int off, List<int> recId) {
    if (off + recId.length > pkt.length) return false;
    for (var i = 0; i < recId.length; i++) {
      if (pkt[off + i] != recId[i]) return false;
    }
    return true;
  }

  Future<void> close() => transport.close();

  // в”Ђв”Ђ С‡С‚РµРЅРёРµ в”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђв”Ђ

  static final _qSettings = _hexFrames(
      'ff 87 91 07 00 28 00 27 00 28 0b 00 28 00 27 00 2d 2c 0a 04 00 0b 00 28 00 27 00 2d 16 00 04 00 0b 00 28 00 27 00 2d 26 00 0a 00 0b 00 28 00 27 00 2d 00 02 20 00 31 ff 00');

  static List<Uint8List> _hexFrames(String hexStr) {
    final bytes = <int>[];
    for (final tok in hexStr.trim().split(RegExp(r'\s+'))) {
      final v = int.parse(tok, radix: 16);
      bytes.add(v);
    }
    return [Uint8List.fromList(bytes)];
  }

  /// РџРµСЂРµСЃС‚СЂРѕРёС‚СЊ РєР°РґСЂ С€Р°Р±Р»РѕРЅР° РёР· hex СЃ РїРѕРґСЃС‚Р°РЅРѕРІРєРѕР№ dst/src Рё РїРµСЂРµСЃС‡С‘С‚РѕРј CRC.
  Uint8List _rebuild(List<int> rawFrame) {
    final body = Uint8List.fromList(rawFrame.sublist(1, rawFrame.length - 3));
    final old = [0x00, 0x28, 0x00, 0x27];
    final newAddr = [...dst, ...src];
    var out = <int>[];
    var i = 0;
    while (i < body.length) {
      if (i + 4 <= body.length && _seqEq(body, i, old)) {
        out.addAll(newAddr);
        i += 4;
      } else {
        out.add(body[i]);
        i++;
      }
    }
    final fr = <int>[0xFF, ...out, crc7(out), 0xFF, 0x00];
    return Uint8List.fromList(fr);
  }

  /// Р§С‚РµРЅРёРµ СЃС‡С‘С‚С‡РёРєРѕРІ С‚СЂР°С„РёРєР°: РїРµСЂРµРґР°РЅРЅС‹Рµ/РїСЂРёРЅСЏС‚С‹Рµ Р±Р°Р№С‚С‹ РґР°РЅРЅС‹С… Рё РіРѕР»РѕСЃР°.
  /// РћС‚РІРµС‚: РјР°СЂРєРµСЂ `00 0E 03 01 01`, РґР°Р»СЊС€Рµ 6-Р±РёС‚РЅС‹Рµ СЃС‡С‘С‚С‡РёРєРё РЅР° СЃРјРµС‰РµРЅРёСЏС…
  /// tx_data=24, rx_data=56, tx_voice=88, rx_voice=120. РљР°Рє read_traffic Python.
  Future<Map<String, int?>> readTraffic() async {
    const seq = 0x82;
    final fr = <int>[0xFF, 0x87, seq, 0x0A];
    fr.addAll(dst);
    fr.addAll(src);
    fr.addAll([0x00, 0x2E, 0x03, 0x01, 0x01]);
    fr.add(crc7(fr.sublist(1)));
    fr.addAll([0xFF, 0x00]);
    final pkts = await xfer(Uint8List.fromList(fr),
        window: const Duration(milliseconds: 600));
    const marker = [0x00, 0x0E, 0x03, 0x01, 0x01];
    for (final pkt in pkts) {
      final idx = indexOfSeq(pkt, marker);
      if (idx < 0) continue;
      final data = pkt.sublist(idx + marker.length, pkt.length - 3);
      final bits = <int>[];
      for (final b in data) {
        for (var k = 0; k < 6; k++) {
          bits.add((b >> k) & 1);
        }
      }
      int? g(int off) => off + 32 <= bits.length
          ? (() {
              var v = 0;
              for (var i = 0; i < 32; i++) {
                v |= bits[off + i] << i;
              }
              return v;
            })()
          : null;
      return {
        'tx_data': g(24),
        'rx_data': g(56),
        'tx_voice': g(88),
        'rx_voice': g(120),
      };
    }
    return {'tx_data': null, 'rx_data': null, 'tx_voice': null, 'rx_voice': null};
  }

  /// Р§С‚РµРЅРёРµ СЃС‚Р°С‚СѓСЃР° СЃРµС‚Рё (РїРѕРґР·Р°РїРёСЃСЊ 0E 05).
  Future<StatusInfo> readStatus() async {
    const tpl = 'ff 87 85 08 00 28 00 27 00 2e 05 00 ff 00';
    final raw = _hexFrames(tpl)[0];
    final frame = _rebuild(raw);
    _parser.reset();
    final pkts = <Uint8List>[];
    final sub = _incoming.stream.listen((f) {
      pkts.add(f);
      if (f[1] == 0x78 || f[1] == 0x6F || f[1] == 0x68) {
        transport.write(makeAck(f[1], f[2]));
      }
    });
transport.write(frame);
    try {
      // По BLE ответ на статус фрагментируется — ждём дольше, чем по USB.
      await Future.delayed(bleMode
          ? const Duration(milliseconds: 1200)
          : const Duration(milliseconds: 400));
      for (final pkt in pkts) {
        if (indexOfSeq(pkt, [0x0E, 0x05]) >= 0) {
          if (bleMode) {
            // РћРўР›РђР”РљРђ: реальный кадр статуса — виден весь ответ устройства
            print('ST len=${pkt.length} ${hex(pkt)}');
          }
          return StatusInfo.fromFrame(pkt);
        }
      }
      if (pkts.isNotEmpty) return StatusInfo.fromFrame(pkts.last);
      return StatusInfo._err('нет ответа');
    } finally {
      sub.cancel();
    }
  }

  /// Р§С‚РµРЅРёРµ РєР»СЋС‡Р°: РЅР°Р»РёС‡РёСЏ (Р·Р°РїРёСЃСЊ 0x2c0a; РїСѓСЃС‚Рѕ = 3F*9).
  Future<({bool present, String? blob})> readKey() async {
    final r = await readRecord([0x2C, 0x0A]);
    final blob = (r != null && r.length >= 23) ? r.sublist(14, 23) : null;
    final present = blob != null && !_allBytes(blob, 0x3F);
    return (present: present, blob: blob != null ? hex(blob) : null);
  }

  /// Логин/пароль PPPoE: записи (0d,0d) и (2d,0d), ASCII в 6-битной упаковке.
  Future<String> readCred(List<int> recId) async {
    final r = await readRecord(recId);
    return r == null ? '' : credFromFrame(r);
  }

  /// Разбор ответа на чтение записи кредов (как `decode_cred_frame`).
  static String credFromFrame(Uint8List fr) {
    if (fr.length < 14) return '';
    final n = fr[12];
    var body = n > 0 ? slice(fr, 13, 13 + n) : slice(fr, 13);
    if (body.isNotEmpty && body[0] == 0x00) body = body.sublist(1);
    var end = body.length;
    while (end > 0 && body[end - 1] == 0x3F) {
      end--;
    }
    var data = body.sublist(0, end);
    if (data.isNotEmpty && data.last == 0x00) {
      data = data.sublist(0, data.length - 1);
    }
    return unpack6Str(data);
  }

  static bool _allBytes(List<int> b, int v) {
    for (final x in b) {
      if (x != v) return false;
    }
    return true;
  }

  /// Р§С‚РµРЅРёРµ СЃР»СѓР¶РµР±РЅС‹С… РїР°СЂР°РјРµС‚СЂРѕРІ (sound_sens, volume Рё С‚.Рґ.).
  Future<Map<String, dynamic>> readParams() async {
    final resp = await xfer(_rebuild(_qSettings[0]),
        window: const Duration(milliseconds: 1500));
    Uint8List? fr43;
    Uint8List? fr32;
    for (final pkt in resp) {
      if (pkt.length == 43) fr43 = pkt;
      if (pkt.length == 32) fr32 = pkt;
    }
    final out = <String, dynamic>{};
    if (fr43 != null) {
      out['sound_sens'] = fr43[35];
      final c = [for (var i = 0; i < 6; i++) fr43[33 + i] & 0x3F];
      out['volume'] = (c[4] + c[5] * 64) ~/ 16;
    }
    if (fr32 != null) {
      final up = unpack6(slice(fr32, 14, 30));
      out['route_disabled'] = (up.isNotEmpty && (up[0] & 1) != 0);
      out['restart_wait'] = up.isEmpty ? 0 : up[0] >> 1;
      out['ack_timeout'] = up.length > 1 ? up[1] : 0;
      out['max_retries'] = up.length > 4 ? up[4] : 0;
      out['autodog'] = up.length > 6 ? up[6] : 0;
      out['keepalive'] = up.length > 9 ? up[9] * 2 : 0;
    }
    return out;
  }

  /// РџРѕР»РЅРѕРµ С‡С‚РµРЅРёРµ: СЃРµС‚СЊ, СЃРІСЏР·Рё, РїР°СЂР°РјРµС‚СЂС‹, РєР»СЋС‡.
  Future<Map<String, dynamic>> readAll(
      {void Function(int done, int total)? onProgress}) async {
    var done = 0;
    final total = 1 + 16 + 1 + 1 + 2;
    void tick() => onProgress?.call(done, total);
    Uint8List? own;
    // РїРѕРІС‚РѕСЂ РєР°Рє read_own СЌС‚Р°Р»РѕРЅР°: Р·Р°РїСЂРѕСЃ В«СЃРѕР±СЃС‚РІРµРЅРЅРѕР№ Р·Р°РїРёСЃРёВ» РёРЅРѕРіРґР° С‚РµСЂСЏРµС‚СЃСЏ
    for (var a = 0; a < 3 && own == null; a++) {
      own = await readRecord([0x00, 0x02]);
      done++;
      tick();
    }
    if (own == null) throw Exception('не читается собственная запись');
    final links = <int, LinkConfig>{};
    for (var n = 1; n <= 16; n++) {
      final fr = await readRecord(linkId(n));
      done++;
      tick();
      if (fr == null) continue;
      // РќРµ С‚СЂРµР±СѓРµРј fr.length >= 58: РєР°Рє РІ Python, РЈРњ/СЃР»РѕС‚ С‡РёС‚Р°РµРј РёР· desc [14:18]
      // РґР°Р¶Рµ РЅР° РєРѕСЂРѕС‚РєРѕРј РєР°РґСЂРµ; С‚РµР»Рѕ Р±РµСЂС‘Рј Р±РµР·РѕРїР°СЃРЅС‹Рј СЃСЂРµР·РѕРј (РјРѕР¶РµС‚ Р±С‹С‚СЊ РєРѕСЂРѕС‡Рµ).
      final body = Uint8List.fromList(slice(fr, 18, 58));
      final (lum, lslot) = decodeDesc(fr);
      final active = body.length >= 15 && !_allBytes(body.sublist(9, 15), 0x3F);
      final rec = NetRecord.decode(body);
      links[n] = LinkConfig(
          active: active,
          um: lum,
          slot: lslot,
          ip: rec.ip,
          portData: rec.portData,
          portVoice: rec.portVoice);
    }
    final net = NetworkConfig.decode(Uint8List.fromList(slice(own, 18, 58)));
    final params = await readParams();
    done++;
    tick();
    final key = await readKey();
    done++;
    tick();
    final login = await readCred([0x0D, 0x0D]);
    done++;
    tick();
    final password = await readCred([0x2D, 0x0D]);
    done++;
    tick();
    return {
      'um': um,
      'slot': slot,
      'network': net,
      'links': links,
      'params': params,
      'key': key,
      'login': login,
      'password': password,
    };
  }
}
