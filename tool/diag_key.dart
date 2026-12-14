import 'dart:async';
import 'dart:io';

import 'package:monoblock_app/core/monoblock/device.dart';
import 'package:monoblock_app/core/monoblock/write.dart';
import 'package:monoblock_app/core/monoblock/key_fp.dart';
import 'tcp_transport.dart';

Future<void> main() async {
  final transport = TcpSocketTransport();
  final dev = MonoblockDevice(transport);
  try {
    final (um, slot) = await dev.open('bridge');
    stdout.writeln('# УМ=$um слот=$slot');
    final before = await dev.readKey();
    stdout.writeln('KEY до: present=${before.present} blob=${before.blob}');
    // запишем ключ "1234"
    final blob = fingerprintFrame('1234');
    stdout.writeln('blob для записи (отпечаток 1234): ${blob.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}');
    await WriteSession(dev).writeAll(
      blob9: blob,
      onProgress: (d, t) {},
    );
    stdout.writeln('ЗАПИСЬ КЛЮЧА ОК');
    // перечитаем
    await Future.delayed(const Duration(seconds: 6));
    final after = await dev.readKey();
    stdout.writeln('KEY после: present=${after.present} blob=${after.blob}');
    await dev.close();
    exit(0);
  } catch (e, st) {
    stdout.writeln('ERR: $e');
    stdout.writeln(st.toString());
    exit(1);
  }
}