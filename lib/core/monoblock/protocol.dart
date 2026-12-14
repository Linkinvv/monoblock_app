import 'dart:typed_data';

/// CRC-7 (poly 0x43) — как `crc7` в monoblock_core.py.
int crc7(List<int> data) {
  var crc = 0;
  for (final b in data) {
    crc ^= b;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 0x80) != 0 ? ((crc << 1) ^ 0x43) & 0xFF : (crc << 1) & 0xFF;
    }
  }
  return crc & 0x7F;
}

/// CRC подтверждений из заводской таблицы (`CRC_TABLE` в monoblock_core.py).
const Map<int, int> _crcTable = {
  0x40: 0x09, 0x41: 0x4A, 0x42: 0x0F, 0x43: 0x4C, 0x44: 0x46, 0x45: 0x05,
  0x46: 0x40, 0x47: 0x03, 0x48: 0x17, 0x49: 0x54, 0x4A: 0x11, 0x4B: 0x52,
  0x4C: 0x58, 0x4D: 0x1B, 0x4E: 0x5E, 0x4F: 0x1D, 0x50: 0x76, 0x51: 0x35,
  0x52: 0x70, 0x53: 0x33, 0x54: 0x39, 0x55: 0x7A, 0x56: 0x3F, 0x57: 0x7C,
  0x58: 0x68, 0x59: 0x2B, 0x5A: 0x6E, 0x5B: 0x2D, 0x5C: 0x27, 0x5D: 0x64,
  0x5E: 0x21, 0x5F: 0x62, 0x60: 0x77, 0x61: 0x34, 0x62: 0x71, 0x63: 0x32,
  0x64: 0x38, 0x65: 0x7B, 0x66: 0x3E, 0x67: 0x7D, 0x68: 0x69, 0x69: 0x2A,
  0x6A: 0x6F, 0x6B: 0x2C, 0x6C: 0x26, 0x6D: 0x65, 0x6E: 0x20, 0x6F: 0x63,
  0x70: 0x08, 0x71: 0x4B, 0x72: 0x0E, 0x73: 0x4D, 0x74: 0x47, 0x75: 0x04,
  0x76: 0x41, 0x77: 0x02, 0x78: 0x16, 0x79: 0x55, 0x7A: 0x10, 0x7B: 0x53,
  0x7C: 0x59, 0x7D: 0x1A, 0x7E: 0x5F, 0x7F: 0x1C,
};

/// Подтверждение кадра устройства — как `make_ack` (тихое, из таблицы).
Uint8List makeAck(int cmdType, int seqRx) {
  var seqTx = (seqRx - 0x40) & 0x7F;
  if (seqTx < 0x40) seqTx = 0x40 + (seqTx % 0x40);
  final respType = cmdType == 0x68 ? 0x86 : 0x87;
  return Uint8List.fromList(
      [0xFF, respType, seqTx, _crcTable[seqTx] ?? 0x00, 0xFF, 0x00]);
}

/// Короткое подтверждение `FF 86 <seq> <crc7> FF 00` (как делала фабрика для ЛБ).
Uint8List ack7(int seq) {
  final head = <int>[0xFF, 0x86, seq & 0xFF];
  return Uint8List.fromList([...head, crc7(head.sublist(1)), 0xFF, 0x00]);
}

/// Запрос каталога: шлётся РОВНО ОДИН раз после открытия порта.
final Uint8List catalogRequest = Uint8List.fromList([
  0xFF, 0x8F, 0x07, 0x00, 0x08, 0x3F, 0x3F, 0x00, 0x28, //
  0x07, 0x10, 0x08, 0x3F, 0x3F, 0x00, 0x28, //
  0x07, 0x20, 0x08, 0x3F, 0x3F, 0x00, 0x28, //
  0x07, 0x30, 0x08, 0x3F, 0x3F, 0x00, 0x28, //
  0x22, 0xFF, 0x00,
]);

/// Разбор потока байтов на кадры (правила `read_frame`): кадр — от `FF` до
/// следующего `FF` включительно, не короче 3 байт; пара `FF 00` — терминатор.
class FrameParser {
  final List<int> _buf = [];

  void reset() => _buf.clear();

  List<Uint8List> add(Iterable<int> chunk) {
    _buf.addAll(chunk);
    final out = <Uint8List>[];

    var i = 0;
    while (true) {
      while (i < _buf.length && _buf[i] != 0xFF) {
        i++;
      }
      if (i >= _buf.length) {
        _buf.clear();
        return out;
      }
      if (i + 1 >= _buf.length) break;
      if (_buf[i + 1] == 0x00) {
        i += 2;
        continue;
      }
      var j = i + 2;
      while (j < _buf.length && _buf[j] != 0xFF) {
        j++;
      }
      if (j >= _buf.length) break;
      final frame = _buf.sublist(i, j + 1);
      if (frame.length >= 3) out.add(Uint8List.fromList(frame));
      i = j + 1;
    }

    _buf.removeRange(0, i);
    if (_buf.length > 4096) _buf.clear();
    return out;
  }
}

/// УМ и слот из кадра каталога (`pkt[3] == 0x2F`, адрес в [4],[5]).
class CatalogInfo {
  final int um;
  final int slot;
  final int b3;
  final int b4;
  const CatalogInfo(this.um, this.slot, this.b3, this.b4);

  static CatalogInfo? fromFrame(Uint8List pkt) {
    if (pkt.length < 6 || pkt[1] != 0x78) return null;
    if (pkt[3] != 0x2F) return null;
    final b3 = pkt[4];
    final b4 = pkt[5];
    return CatalogInfo((b3 << 2) | (b4 >> 4), b4 & 0xF, b3, b4);
  }

  int get dstB4 => ((b4 & 0xF0) | ((b4 & 0x0F) + 1)) & 0xFF;

  @override
  String toString() => 'УМ $um, слот $slot';
}

String hex(List<int> bytes) => bytes
    .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
    .join(' ');

/// Безопасный срез как Python `bs[a:b]`: не бросает за границы, обрезает до
/// длины списка. В Dart `sublist` бросает RangeError на коротких кадрах, из-за
/// чего падали чтение статуса/ЛБ и запись («Valid value range empty: 56»).
List<int> slice(List<int> bs, int start, [int? end]) {
  final s = start < 0 ? 0 : (start > bs.length ? bs.length : start);
  final e =
      end == null ? bs.length : (end < 0 ? 0 : (end > bs.length ? bs.length : end));
  if (e <= s) return [];
  return bs.sublist(s, e);
}

// ─────────────────────────── битовая упаковка ────────────────────────────

/// 40-байтовое тело записи → список битов (по 6 бит на байт, LSB-first).
List<int> bitsOf(List<int> bs) {
  final out = <int>[];
  for (final b in bs) {
    for (var k = 0; k < 6; k++) {
      out.add((b >> k) & 1);
    }
  }
  return out;
}

List<int> packBits(List<int> bits) {
  final out = <int>[];
  for (var i = 0; i + 5 < bits.length; i += 6) {
    var v = 0;
    for (var k = 0; k < 6; k++) {
      v |= bits[i + k] << k;
    }
    out.add(v);
  }
  return out;
}

int _get32(List<int> body, int off) {
  final bits = bitsOf(body);
  var v = 0;
  for (var i = 0; i < 32; i++) {
    if (off + i >= bits.length) break;
    v |= bits[off + i] << i;
  }
  return v;
}

int _port3(List<int> b) {
  final c = b.map((x) => x & 0x3F).toList();
  // Недостающие байты (короткий кадр) считаем нулями
  while (c.length < 3) {
    c.add(0);
  }
  final v = c[0] | (c[1] << 6) | (c[2] << 12);
  return (((v >> 2) & 0xFF) << 8) | ((v >> 10) & 0xFF);
}

int _voice3(List<int> b) {
  final c = b.map((x) => x & 0x3F).toList();
  while (c.length < 3) {
    c.add(0);
  }
  final v = c[0] | (c[1] << 6) | (c[2] << 12);
  final lo = v & 0xFFFF;
  return ((lo & 0xFF) << 8) | ((lo >> 8) & 0xFF);
}

int ipLe(String s) {
  final p = s.split('.').map(int.parse).toList();
  return p[0] | (p[1] << 8) | (p[2] << 16) | (p[3] << 24);
}

String ipStr(int v) => '${v & 0xFF}.${(v >> 8) & 0xFF}.${(v >> 16) & 0xFF}.${(v >> 24) & 0xFF}';

class NetRecord {
  final String ip;
  final String mask;
  final String gw;
  final int portData;
  final int portVoice;
  const NetRecord(this.ip, this.mask, this.gw, this.portData, this.portVoice);

  static NetRecord decode(List<int> body40) => NetRecord(
        ipStr(_get32(body40, 56)),
        ipStr(_get32(body40, 88)),
        ipStr(_get32(body40, 120)),
        _port3(body40.sublist(33, 36)),
        _voice3(body40.sublist(36, 39)),
      );

  NetRecord copyWith({
    String? ip,
    String? mask,
    String? gw,
    int? portData,
    int? portVoice,
  }) {
    return NetRecord(
      ip ?? this.ip,
      mask ?? this.mask,
      gw ?? this.gw,
      portData ?? this.portData,
      portVoice ?? this.portVoice,
    );
  }
}

/// Применяет правки к 40-байтовому телу записи (как `patch_record`).
/// Если тело короче 40 байт (живые кадры связи бывают <58), добиваем нулями,
/// чтобы битовые поля (включая порты на 216..233 бит) не выходили за границы.
List<int> patchRecord(List<int> body40,
    {String? ip, String? mask, String? gw, int? portData, int? portVoice}) {
  var body = body40;
  if (body.length < 40) {
    body = [...body, ...List.filled(40 - body.length, 0)];
  }
  final bits = bitsOf(body);

  void setBits(int off, int v, int n) {
    for (var i = 0; i < n; i++) {
      bits[off + i] = (v >> i) & 1;
    }
  }

  if (ip != null) setBits(56, ip.isEmpty ? 0 : ipLe(ip), 32);
  if (mask != null) setBits(88, mask.isEmpty ? 0 : ipLe(mask), 32);
  if (gw != null) setBits(120, gw.isEmpty ? 0 : ipLe(gw), 32);
  if (portData != null) {
    final v = 3 | (((portData >> 8) & 0xFF) << 2) | ((portData & 0xFF) << 10);
    setBits(33 * 6, v, 18);
  }
  if (portVoice != null) {
    final sw = ((portVoice & 0xFF) << 8) | ((portVoice >> 8) & 0xFF);
    final v = (3 << 16) | (sw & 0xFFFF);
    setBits(36 * 6, v, 18);
  }
  return packBits(bits);
}

/// Разбор 64-байтового кадра read_record/владения: [18..58) — тело, [14..18) — desc.
Uint8List _bodyOf(Uint8List fr) => Uint8List.sublistView(fr, 18, 58);

/// Идентификатор связи n (1..16) -> (rid высокий, rid низкий).
List<int> linkId(int n) => [(n % 2 == 1 ? 0x20 : 0x00), 0x02 + n ~/ 2];

/// Упаковка desc 3 значений по 6 бит в 4 байта (как `pack6`).
List<int> pack6(List<int> vals) {
  final val = vals[0] | (vals[1] << 8) | (vals[2] << 16);
  return [for (var i = 0; i < 4; i++) (val >> (6 * i)) & 0x3F];
}

/// Декодирование desc из кадра: (um, slot) — как `decode_desc`.
(int, int) decodeDesc(Uint8List frame) {
  final u = unpack6(slice(frame, 14, 18));
  return (u.length > 1 ? u[1] : 0, u.length > 2 ? u[2] : 0);
}

/// 6-битная распаковка (как `_unpack6`). Без 64-битного int: значения могут
/// занимать >64 бит (статус/параметры), поэтому собираем байты из битов.
List<int> unpack6(List<int> dataBytes) {
  final c = dataBytes.map((b) => b & 0x3F).toList();
  final outLen = (c.length * 6) ~/ 8;
  final bits = <int>[];
  for (final v in c) {
    for (var k = 0; k < 6; k++) {
      bits.add((v >> k) & 1);
    }
  }
  return [
    for (var i = 0; i < outLen; i++)
      (() {
        var byte = 0;
        for (var k = 0; k < 8; k++) {
          byte |= bits[i * 8 + k] << k;
        }
        return byte;
      })()
  ];
}

/// ASCII -> 6-битная упаковка (как `pack6_str`): LSB-first, добивка нулями.
List<int> pack6Str(String s) {
  final bits = <int>[];
  for (final ch in s.codeUnits) {
    for (var k = 0; k < 8; k++) {
      bits.add((ch >> k) & 1);
    }
  }
  while (bits.length % 6 != 0) {
    bits.add(0);
  }
  return packBits(bits);
}

/// 6-битная упаковка -> ASCII (как `unpack6_str`).
String unpack6Str(List<int> bs) =>
    String.fromCharCodes(unpack6(bs).map((b) => b & 0x7F));

// ─────────────────────────── параметры ────────────────────────────────────
const ParamOrder = [0x0B, 0x0C, 0x13, 0x14, 0x15, 0x16, 0x17];

const BaseBlocks = {
  0x0B: [0x30, 0x02, 0x03],
  0x0C: [0x10, 0x03, 0x03],
  0x13: [0x0A, 0x00, 0x3F],
  0x14: [0x00, 0x10, 0x07],
  0x15: [0x00, 0x14, 0x03],
  0x16: [0x00, 0x20, 0x0B],
  0x17: [0x1A, 0x3D, 0x3F],
};

List<int> encodeParam(int addr, int value, {List<int>? base, bool? route}) {
  base = base ?? BaseBlocks[addr]!;
  if (addr == 0x0B || addr == 0x0C) {
    final x = (value & 0x3F) << 4;
    return [x & 0x3F, (x >> 6) & 0x3F, ((x >> 12) & 0x3F) | 3];
  }
  if (addr == 0x13) {
    final x = value << 3;
    return [0x0A, x & 0x3F, ((((x >> 6) << 2) & 0x3F) | 3)];
  }
  if (addr == 0x14 || addr == 0x15 || addr == 0x16) {
    final x = addr == 0x14 ? (value << 3) : (value << 2);
    return [0x00, x & 0x3F, ((((x >> 6) << 2) & 0x3F) | 3)];
  }
  if (addr == 0x17) {
    final h = value >> 1;
    if (route == null) {
      return [h & 0x3F, (base[1] & 0xFC) | ((h >> 6) & 3), base[2]];
    }
    if (route) {
      return [h & 0x3F, ((h >> 6) & 3) | 0x00, 0x03];
    }
    return [h & 0x3F, ((h >> 6) & 3) | 0x3C, 0x3F];
  }
  throw ArgumentError('addr $addr');
}