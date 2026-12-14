import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:monoblock_app/core/monoblock/protocol.dart';
import 'package:monoblock_app/core/monoblock/device.dart';

int _h(String s) => int.parse(s, radix: 16);
List<int> _hex(String s) => s.trim().split(RegExp(r'\s+')).map(_h).toList();

void main() {
  group('unpack6 (живой кадр статуса)', () {
    test('статус декодируется как Python', () {
      // Питон-эталон: idx=9, data=pkt[11:], dec...
      const raw =
          'ff 78 99 34 00 37 00 38 00 0e 05 00 3c 0f 00 00 00 00 30 03 04 30 2a 20 2f 1a 38 00 23 1a 00 23 3d 3f 3f 3f 03 00 30 28 06 10 00 20 00 00 00 00 00 00 02 08 20 00 02 45 30 ff';
      final pkt = Uint8List.fromList(_hex(raw));
      final idx = indexOfSeq(pkt, [0x0E, 0x05]);
      expect(idx, 9);
      final data = slice(pkt, idx + 2);
      final dec = unpack6(data);
      // mac dec[0..5]
      expect('${[for (var i = 0; i < 6; i++) dec[i]
              .toRadixString(16)
              .padLeft(2, '0')
              .toUpperCase()]
          .join(':')}',
          '00:FF:00:00:00:C0');
      expect(dec[6], 3); // ЕСТЬ СВЯЗЬ
      expect(dec[7], 1); // Static
      expect((dec[8] << 8) | dec[9], 44000);
      expect((dec[10] << 8) | dec[11], 44001);
      expect('${dec[12]}.${dec[13]}.${dec[14]}.${dec[15]}', '192.168.1.99');
      expect('${dec[16]}.${dec[17]}.${dec[18]}.${dec[19]}', '255.255.255.0');
      expect('${dec[20]}.${dec[21]}.${dec[22]}.${dec[23]}', '192.168.1.1');
    });

    test('StatusInfo.fromFrame даёт IP/маску/шлюз', () {
      const raw =
          'ff 78 99 34 00 37 00 38 00 0e 05 00 3c 0f 00 00 00 00 30 03 04 30 2a 20 2f 1a 38 00 23 1a 00 23 3d 3f 3f 3f 03 00 30 28 06 10 00 20 00 00 00 00 00 00 02 08 20 00 02 45 30 ff';
      final info = StatusInfo.fromFrame(Uint8List.fromList(_hex(raw)));
      expect(info.ip, '192.168.1.99');
      expect(info.mask, '255.255.255.0');
      expect(info.gateway, '192.168.1.1');
      expect(info.connState, 'ЕСТЬ СВЯЗЬ');
      expect(info.portData, 44000);
      expect(info.portVoice, 44001);
    });
  });

  group('decodeDesc (живой кадр связи с УМ)', () {
    test('desc 00 0c 30 01 -> ум=3 слот=7', () {
      // обёртка: 14 байт до desc, сам desc
      final fr = Uint8List.fromList([
        ...List.filled(14, 0),
        ..._hex('00 0c 30 01'),
      ]);
      final (um, slot) = decodeDesc(fr);
      expect(um, 3);
      expect(slot, 7);
    });
  });

  group('slice безопасен', () {
    test('не бросает на коротком списке', () {
      final s = slice([1, 2, 3], 18, 58);
      expect(s, isEmpty);
      final s2 = slice([1, 2, 3], 1, 58);
      expect(s2, [2, 3]);
    });
  });
}