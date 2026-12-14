import 'dart:async';
import 'dart:typed_data';

import 'protocol.dart';
import 'session.dart';
import 'device.dart';
import 'key_fp.dart';

/// Сессия записи всех настроек — порт nt_session.py (C:\neiro\shifr).
/// Байт-структурно идентична NodeTool: параметры (2 кадра) -> 17 записей
/// (сеть + 16 связей) с 16 чтениями -> кадр ключа+PPPoE -> commit+пауза+finish.
class WriteSession {
  final MonoblockDevice dev;

  WriteSession(this.dev);

  /// Записать всё. network — NetworkConfig?, links — активные связи
  /// (n, ip, um, slot, pd, pv), params — маппинг имя->значение,
  /// blob9 — 9 байт отпечатка ключа (null = пропустить кадр ключа).
  Future<void> writeAll({
    NetworkConfig? network,
    List<({int n, String? ip, int um, int slot, int pd, int pv, bool clear})>? links,
    Map<String, dynamic>? params,
    Uint8List? blob9,
    int connType = 1,
    String login = '',
    String password = '',
    void Function(int done, int total)? onProgress,
  }) async {
    var seq = 0x81;
    var ctr = 0x28;

    final s = dev.src;
    final d = dev.dst;
    var done = 0;
    // параметры(2) + записи(17 write + 16 readback) + ключ/pppoe(до 2) + commit/finish(2)
    final total = 2 + 33 + (blob9 != null ? 3 : 0) + 2;
    void tick2() {
      onProgress?.call(done, total);
    }

    Future<void> emit(List<int> fr, {bool advanceCtr = true}) async {
      await dev.xfer(Uint8List.fromList(fr), window: const Duration(milliseconds: 60));
      seq = (seq + 1) & 0xFF;
      if (advanceCtr) ctr = (ctr + 1) & 0xFF;
      done++;
      tick2();
    }

    // 1. параметры: реальные значения устройства (NodeTool) + введённые
    final data = Map<int, List<int>>.from(ntParamData);
    if (params != null) {
      for (final e in params.entries) {
        for (final addr in ParamOrder) {
          if (addrName(addr) == e.key) {
            final route = e.key == 'route' ? e.value as bool? : null;
            final v = e.key == 'route' ? (params['keepalive'] ?? 180) as int : e.value as int;
            data[addr] = route == null
                ? encodeParam(addr, v)
                : encodeParam(addr, v, route: route);
          }
        }
      }
    }
    final (paramFrames, seqAfter) =
        buildParamFrames(d, s, seq, data);
    for (final f in paramFrames) {
      await emit(f, advanceCtr: false);
    }
    seq = seqAfter;

    // 2. 17 записей: сеть (0x00,0x02) + связи
    final recs = <List<int>>[
      [0x00, 0x02],
      ...[for (var n = 1; n <= 16; n++) linkId(n)],
    ];
    for (var i = 0; i < recs.length; i++) {
      final rid = recs[i];
      final r = await dev.readRecord(rid);
      if (r == null) continue;
      final body = Uint8List.fromList(slice(r, 18, 58)).toList();
      List<int> desc;
      if (rid[0] == 0x00 && rid[1] == 0x02) {
        desc = [0, 0, 0, 0];
        if (network != null) {
body
              ..clear()
              ..addAll(patchRecord(body,
                  ip: network.ip,
                  mask: network.mask,
                  gw: network.gw,
                  portData: network.portData > 0 ? network.portData : null,
                  portVoice: network.portVoice > 0 ? network.portVoice : null));
        }
      } else {
        desc = r.length > 18 ? r.sublist(14, 18) : [0x3F, 0x3F, 0x3F, 0x3F];
        final n = linkIndex(rid);
        if (links != null) {
          for (final l in links) {
            if (l.n != n) continue;
            if (l.clear) {
              body..clear()..addAll(List.filled(40, 0x3F));
              desc = [0x3F, 0x3F, 0x3F, 0x3F];
            } else {
              body..clear()..addAll(patchRecord(body,
                  ip: (l.ip != null && l.ip!.isNotEmpty) ? l.ip : null,
                  portData: l.pd > 0 ? l.pd : null,
                  portVoice: l.pv > 0 ? l.pv : null));
              desc = pack6([0, l.um, l.slot]);
            }
          }
        }
      }
      await emit(buildWrite(seq, rid, desc, d, s, body, ctr));
      if (i < ntReadbackRids.length) {
        await emit(buildReadback(seq, d, s, ntReadbackRids[i], ctr));
      }
    }

    // 3. ключ + тип соединения (в нём же логин PPPoE) + пароль PPPoE
    if (blob9 != null) {
      await emit(buildKeyFrame(seq, d, s, blob9, ctr));
      await emit(buildConnTypeFrame(seq, d, s, connType, login, ctr));
      await emit(buildCredFrame(seq, [0x2D, 0x0D], password, d, s, ctr));
    }

    // 4. commit + пауза + finish (commit-значение = счётчик)
    final commit = buildCommit(ctr);
    dev.transport.write(commit);
    done++;
    tick2();
    await Future.delayed(const Duration(seconds: 2));
    dev.transport.write(buildFinish(d, s));
    done++;
    tick2();
    await Future.delayed(const Duration(milliseconds: 300));
  }

  static int linkIndex(List<int> rid) {
    for (var n = 1; n <= 16; n++) {
      final l = linkId(n);
      if (l[0] == rid[0] && l[1] == rid[1]) return n;
    }
    return -1;
  }

  static String? addrName(int addr) => switch (addr) {
        0x0B => 'sound_sens',
        0x0C => 'volume',
        0x13 => 'restart_wait',
        0x14 => 'ack_timeout',
        0x15 => 'max_retries',
        0x16 => 'autodog',
        0x17 => 'keepalive',
        _ => null,
      };
}