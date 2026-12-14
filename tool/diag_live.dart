import 'dart:async';
import 'dart:io';

import 'package:monoblock_app/core/monoblock/device.dart';
import 'package:monoblock_app/core/monoblock/lb.dart';
import 'package:monoblock_app/core/monoblock/write.dart';
import 'package:monoblock_app/core/monoblock/key_fp.dart';
import 'tcp_transport.dart';

Future<void> main(List<String> args) async {
  final action = args.isNotEmpty ? args[0] : 'lb'; // lb | write | status
  final transport = TcpSocketTransport();
  final dev = MonoblockDevice(transport);

  try {
    final (um, slot) = await dev.open('bridge');
    stdout.writeln('# УМ=$um слот=$slot dst=${dev.dst} src=${dev.src}');

    if (action == 'status') {
      try {
        final st = await dev.readStatus();
        stdout.writeln('СТАТУС: ${st.ip} ${st.mask} ${st.connState}');
        final tr = await dev.readTraffic();
        stdout.writeln('ТРАФИК: $tr');
      } catch (e, st) {
        stdout.writeln('ERR статус: $e\n$st');
      }
    } else if (action == 'lb') {
      try {
        final ctl = LbController(dev);
        final s = await ctl.read();
        stdout.writeln('ЛБ: cells=${s.cells} reds=${s.reds}');
      } catch (e, st) {
        stdout.writeln('ERR ЛБ: $e');
        stdout.writeln(st.toString());
      }
    } else if (action == 'write') {
      try {
        final blob = fingerprintFrame('');
        await WriteSession(dev).writeAll(
          network: NetworkConfig(
              ip: '192.168.1.99', mask: '255.255.255.0', gw: '192.168.1.1',
              portData: 44000, portVoice: 44001),
          links: [
            (n: 1, ip: '192.168.1.14', um: 3, slot: 7, pd: 44000, pv: 44001, clear: false),
            for (var n = 2; n <= 16; n++)
              (n: n, ip: null, um: 0, slot: 0, pd: 0, pv: 0, clear: true),
          ],
          params: {
            'sound_sens': 3, 'volume': 10, 'autodog': 10, 'restart_wait': 0,
            'keepalive': 60, 'max_retries': 5, 'ack_timeout': 10,
          },
          blob9: blob,
          onProgress: (d, t) { if (d == t) stdout.writeln('  progress $d/$t'); },
        );
        stdout.writeln('ЗАПИСЬ ОК');
      } catch (e, st) {
        stdout.writeln('ERR запись: $e');
        stdout.writeln(st.toString());
      }
    }
    await dev.close();
    exit(0);
  } catch (e, st) {
    stdout.writeln('ВЕРХНИЙ ERR: $e');
    stdout.writeln(st.toString());
    exit(1);
  }
}