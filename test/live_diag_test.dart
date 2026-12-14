import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:monoblock_app/core/monoblock/device.dart';
import 'package:monoblock_app/core/monoblock/lb.dart';
import 'package:monoblock_app/core/monoblock/write.dart';
import 'package:monoblock_app/core/monoblock/key_fp.dart';
import 'tcp_transport.dart';

/// Живой прогон через Python COM-мост (com_bridge.py). Запуск:
///   py -3.12 com_bridge.py COM4 9600 17001   (в отдельном процессе)
///   flutter test test/live_diag_test.dart -r expanded
void main() {
  final action = Platform.environment['DIAG_ACTION'] ?? 'lb';

  test('Живой $action', () async {
    final transport = TcpSocketTransport();
    final dev = MonoblockDevice(transport);
    final ok = await transport.open('bridge');
    expect(ok, isTrue, reason: 'мост не открыт');
    final (um, slot) = await dev.open('bridge');
    // ignore: avoid_print
    print('# УМ=$um слот=$slot dst=${dev.dst} src=${dev.src}');

    if (action == 'status') {
      final st = await dev.readStatus();
      // ignore: avoid_print
      print('СТАТУС: ${st.ip} ${st.mask} ${st.gateway} ${st.connState}');
      final tr = await dev.readTraffic();
      // ignore: avoid_print
      print('ТРАФИК: $tr');
    } else if (action == 'lb') {
      final ctl = LbController(dev);
      final s = await ctl.read();
      // ignore: avoid_print
      print('ЛБ: cells=${s.cells} reds=${s.reds}');
    } else if (action == 'write') {
      final blob = fingerprintFrame('');
      await WriteSession(dev).writeAll(
        blob9: blob,
        onProgress: (d, t) => print('  progress $d/$t'),
      );
      // ignore: avoid_print
      print('ЗАПИСЬ ОК');
    }
    await dev.close();
  }, timeout: const Timeout(Duration(seconds: 60)));
}