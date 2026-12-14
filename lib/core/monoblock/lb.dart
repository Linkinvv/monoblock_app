import 'dart:async';
import 'dart:typed_data';

import 'protocol.dart';
import 'device.dart';

/// Логика панели ЛБ — порт из C:\KLSH proj\app\monoblock_core.py
/// (read_lb / exclude_lb) и lb_panel.py.
const lbBlocks = [0x20, 0x21, 0x22, 0x23];
const lbCount = 31;
const lbPerBlock = 16;
const _lbErrTail = 0x22;

/// Позиция ячейки (1..16) в 18-битной нагрузке блока.
const _lbCellBit = {
  1: 9, 2: 10, 3: 11, 4: 14, 5: 15, 6: 16, 7: 17, 8: 0,
  9: 1, 10: 2, 11: 3, 12: 4, 13: 5, 14: 6, 15: 7, 16: 8,
};

/// Кадр «FF 86 ...» для по-блочных запросов ЛБ.
Uint8List buildFf86(int seq, int first, List<List<int>> entries,
    List<int> dst, List<int> src) {
  final fr = <int>[0xFF, 0x86, seq & 0xFF, first];
  for (final e in entries) {
    fr.addAll(dst);
    fr.addAll(src);
    fr.addAll(e);
  }
  fr.add(crc7(fr.sublist(1)));
  fr.addAll([0xFF, 0x00]);
  return Uint8List.fromList(fr);
}

/// Кадр «Исключить ЛБ N» — как заводская программа.
Uint8List buildLbExclude(int n, List<int> dst, List<int> src, {int seq = 0x92}) {
  final a = n ~/ 4;
  final x = (n % 4) * 0x10;
  final entries = [
    [0x00, 0x31, a, x, 0x00, 0x08],
    [0x00, 0x2A, 0x20, 0x09],
    [0x00, 0x39, a, x + 2],
  ];
  return buildFf86(seq, 0x0A, entries, dst, src);
}

/// Кадр чтения записей состояния ЛБ (op 0x39), батч по 6.
Uint8List buildRecordReadFrame(int seq, List<List<int>> ids, List<int> dst,
    List<int> src, int tag) {
  final fr = <int>[0xFF, 0x86, seq & 0xFF, 0x09];
  for (var i = 0; i < ids.length; i++) {
    final (a, b) = (ids[i][0], ids[i][1]);
    fr.addAll(dst);
    fr.addAll(src);
    fr.addAll([0x00, 0x39, a, b]);
    fr.add(i < ids.length - 1 ? 0x09 : (tag & 0xFF));
  }
  fr.add(crc7(fr.sublist(1)));
  fr.addAll([0xFF, 0x00]);
  return Uint8List.fromList(fr);
}

/// Декодирование блоков в множество «на связи».
Set<int> decodeLbBlocks(List<List<int>?> blocks) {
  final cells = <int>{};
  for (var gi = 0; gi < blocks.length; gi++) {
    final data = blocks[gi];
    if (data == null || data.isEmpty) continue;
    final bits = <int>[];
    for (final b in data) {
      for (var k = 0; k < 6; k++) {
        bits.add((b >> k) & 1);
      }
    }
    final base = gi * lbPerBlock;
    for (var c = 1; c <= lbPerBlock; c++) {
      final p = _lbCellBit[c];
      if (p != null && p < bits.length && bits[p] == 1) {
        final n = base + c;
        if (n >= 1 && n <= lbCount) cells.add(n);
      }
    }
  }
  return cells;
}

/// Координата записи (A,B) для ЛБ n.
List<int> lbRecordId(int n) => [n ~/ 4, ((n % 4) << 4) | 0x02];

/// (greens, reds) из блоков и записей.
(Set<int>, Set<int>) decodeLbState(List<List<int>?> blocks,
    Map<List<int>, List<int>> records) {
  final present = decodeLbBlocks(blocks);
  final greens = <int>{};
  final reds = <int>{};
  for (var n = 1; n <= lbCount; n++) {
    final rec = records[lbRecordId(n)];
    final fault = rec != null && rec.length >= 6 && rec[5] == _lbErrTail;
    late bool online;
    if (fault) {
      reds.add(n);
      online = (rec[3] & 0x04) != 0 || (rec[0] & 0x10) != 0;
    } else {
      online = true;
    }
    if (present.contains(n) && online) greens.add(n);
  }
  return (greens, reds);
}

/// Состояние ЛБ для окна приложения.
class LbState {
  final List<int> cells;
  final List<int> reds;
  final Map<List<int>, List<int>> records;
  const LbState({required this.cells, required this.reds, required this.records});
}

class LbController {
  final MonoblockDevice dev;
  int _seq = 0x81;
  int _tag = 0x40;

  LbController(this.dev);

  int _nextSeq() {
    _seq = _seq >= 0xFE ? 0x81 : _seq + 1;
    return _seq;
  }

  List<int> _lbSrc() {
    final d = dev.dst;
    return [d[0], (d[1] - 2) & 0xFF];
  }

  /// Чтение блоков состояния ЛБ.
  Future<List<List<int>?>> readBlocks() async {
    final out = <int, List<int>?>{for (final b in lbBlocks) b: null};
    final s = _lbSrc();
    final allBlocks = [
      for (var i = 0; i < lbBlocks.length; i++)
        [0x00, 0x2A, lbBlocks[i], i == lbBlocks.length - 1 ? 0x09 : 0x08]
    ];
    // единый кадр со всеми блоками
    final pkts = await dev.xfer(
        buildFf86(_nextSeq(), 0x08, allBlocks, dev.dst, s),
        window: const Duration(milliseconds: 1200));
    for (final pkt in pkts) {
      var j = indexOfSeq(pkt, [0x00, 0x0A]);
      while (j >= 0) {
        if (j + 6 <= pkt.length) {
          final b2 = pkt[j + 2];
          if (out.containsKey(b2) && out[b2] == null) {
            out[b2] = slice(pkt, j + 3, j + 6);
          }
        }
        j = indexOfSeq(pkt, [0x00, 0x0A], j + 3);
      }
    }
    return [for (final b in lbBlocks) out[b]];
  }

  /// Чтение записей состояния (op 0x39), батчами по 6.
  Future<Map<List<int>, List<int>>> readRecords() async {
    final ids = <List<int>>[
      for (var a = 0; a < 8; a++)
        ...[
          [a, 0x02],
          [a, 0x12],
          [a, 0x22],
          [a, 0x32],
        ]
    ];
    final s = _lbSrc();
    final out = <List<int>, List<int>>{};
    for (var start = 0; start < ids.length; start += 6) {
      final end = start + 6 < ids.length ? start + 6 : ids.length;
      final chunk = ids.sublist(start, end);
      final fr = buildRecordReadFrame(
          _nextSeq(), chunk, dev.dst, s, _tag);
      _tag = 0x40 + ((_tag - 0x40 + 1) & 0x3F);
      final pkts = await dev.xfer(fr, window: const Duration(milliseconds: 800));
      for (final pkt in pkts) {
        var j = indexOfSeq(pkt, [0x00, 0x19]);
        while (j >= 0) {
          if (j + 10 <= pkt.length) {
            out[[pkt[j + 2], pkt[j + 3]]] = slice(pkt, j + 4, j + 10);
          }
          j = indexOfSeq(pkt, [0x00, 0x19], j + 3);
        }
      }
    }
    return out;
  }

  /// Полное состояние ЛБ.
  Future<LbState> read() async {
    final blocks = await readBlocks();
    final records = await readRecords();
    final (greens, reds) = decodeLbState(blocks, records);
    return LbState(
        cells: greens.toList()..sort(),
        reds: reds.toList()..sort(),
        records: records);
  }

  /// Исключение ЛБ N; возвращает новый блок 0x20.
  Future<List<int>?> exclude(int n) async {
    final blocks = await dev.xfer(
        buildLbExclude(n, dev.dst, _lbSrc(), seq: _nextSeq()),
        window: const Duration(milliseconds: 1300));
    for (final pkt in blocks) {
      final j = indexOfSeq(pkt, [0x00, 0x0A, 0x20]);
      if (j >= 0 && j + 6 <= pkt.length) return slice(pkt, j + 3, j + 6);
    }
    return null;
  }
}