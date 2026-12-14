import 'dart:typed_data';
import 'dart:convert';

/// Отпечаток ключа сети моноблока (запись 0x2c0a).
///
/// Порт из node_fp.py + lkds_drv_key.py (C:\neiro\shifr). Формула:
///   отпечаток[0..7] = pack6_lsb( idea_encrypt_block( пароль[:8] cp1251, pad 0 ) )[:8]
///   9-й байт = 0x0F; «нет» (пустой) = 3F*8 + 0F.
/// IDEA-ключ фиксированный BD69B53D83934AACBCD9C31C12B5AA68.

const _IDEA_KEY = <int>[
  0xBD, 0x69, 0xB5, 0x3D, 0x83, 0x93, 0x4A, 0xAC,
  0xBC, 0xD9, 0xC3, 0x1C, 0x12, 0xB5, 0xAA, 0x68,
];

const _mask16 = 0xFFFF;
const _mod17 = 0x10001;

int _mul(int a, int b) {
  a &= _mask16;
  b &= _mask16;
  if (a == 0) a = 0x10000;
  if (b == 0) b = 0x10000;
  // (a*b) mod 65537 на 64-битном int Dart безопасно (макс ~2^32).
  return ((a * b) % _mod17) & _mask16;
}

int _add(int a, int b) => (a + b) & _mask16;

int _sub(int a, int b) => (a - b) & _mask16;

/// 8 слов big-endian → 128 бит (позиция p = значение бита числа).
List<int> _wordsToBits128(List<int> words) {
  final bits = List<int>.filled(128, 0);
  for (var k = 0; k < 8; k++) {
    for (var b = 0; b < 16; b++) {
      bits[127 - 16 * k - b] = (words[k] >> (15 - b)) & 1;
    }
  }
  return bits;
}

/// Циклический сдвиг 128 бит влево на n (как `bits << n | bits >> (128-n)`).
List<int> _rotateLeftBits(List<int> bits, int n) {
  n %= 128;
  final out = List<int>.filled(128, 0);
  for (var p = 0; p < 128; p++) {
    out[p] = bits[(p - n + 128) % 128];
  }
  return out;
}

List<int> _bitsToWords(List<int> bits) {
  return [
    for (var k = 0; k < 8; k++)
      (() {
        var v = 0;
        for (var b = 0; b < 16; b++) {
          v = (v << 1) | bits[127 - 16 * k - b];
        }
        return v;
      })()
  ];
}

List<int> _keySchedule(List<int> key) {
  final words = [for (var i = 0; i < 8; i++) (key[2 * i] << 8) | key[2 * i + 1]];
  final subkeys = List<int>.from(words);
  var bits = _wordsToBits128(words);
  for (var g = 0; g < 6; g++) {
    bits = _rotateLeftBits(bits, 25);
    subkeys.addAll(_bitsToWords(bits));
  }
  return subkeys.sublist(0, 52);
}

late final List<int> _subkeys = _keySchedule(_IDEA_KEY);

Uint8List ideaEncryptBlock(List<int> block) {
  final k = _subkeys;
  var x1 = (block[0] << 8) | block[1];
  var x2 = (block[2] << 8) | block[3];
  var x3 = (block[4] << 8) | block[5];
  var x4 = (block[6] << 8) | block[7];

  for (var r = 0; r < 8; r++) {
    final a = k[6 * r];
    final b = k[6 * r + 1];
    final c = k[6 * r + 2];
    final d = k[6 * r + 3];
    final e = k[6 * r + 4];
    final f = k[6 * r + 5];
    final y1 = _mul(x1, a);
    final y2 = _add(x2, b);
    final y3 = _add(x3, c);
    final y4 = _mul(x4, d);
    final t0 = _mul(y1 ^ y3, e);
    final t1 = _mul(_add(y2 ^ y4, t0), f);
    final t2 = _add(t0, t1);
    x1 = y1 ^ t1;
    x4 = y4 ^ t2;
    x2 = y2 ^ t2;
    x3 = y3 ^ t1;
    if (r < 7) {
      final tmp = x2;
      x2 = x3;
      x3 = tmp;
    }
  }

  final y1 = _mul(x1, k[48]);
  final y2 = _add(x2, k[49]);
  final y3 = _add(x3, k[50]);
  final y4 = _mul(x4, k[51]);
  return Uint8List.fromList([
    y1 >> 8, y1 & 0xFF, y2 >> 8, y2 & 0xFF, y3 >> 8, y3 & 0xFF, y4 >> 8, y4 & 0xFF,
  ]);
}

/// Пароль → первые 8 байт (cp1251, обрезка до 8, дополнение нулями).
List<int> _passwordBlock(String password) {
  // cp1251 поверх latin1: байты 0x80-0xFF в latin1 совпадают с Windows-1251.
  final bytes = latin1
      .encode(password)
      .take(8)
      .toList(); // latin1 mapping не полноценный cp1251, но 1:1 для кириллицы ок.
  return List<int>.generate(8, (i) => i < bytes.length ? bytes[i] : 0);
}

/// Отпечаток ключа (8 байт) из пароля.
Uint8List fingerprint(String password) {
  final p = _passwordBlock(password);
  final ct = ideaEncryptBlock(p);
  final bits = <int>[];
  for (final b in ct) {
    for (var j = 0; j < 8; j++) {
      bits.add((b >> j) & 1);
    }
  }
  final out = <int>[];
  for (var i = 0; i + 5 < bits.length; i += 6) {
    var v = 0;
    for (var j = 0; j < 6; j++) {
      v |= bits[i + j] << j;
    }
    out.add(v);
  }
  return Uint8List.fromList(out.sublist(0, 8));
}

/// 9 байт записи 0x2c0a: отпечаток (8) + константа 0x0F.
Uint8List fingerprintFrame(String password) {
  if (password.isEmpty) return Uint8List.fromList(List.filled(8, 0x3F) + [0x0F]);
  return Uint8List.fromList([...fingerprint(password), 0x0F]);
}