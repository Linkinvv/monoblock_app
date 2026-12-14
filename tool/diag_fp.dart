import 'package:monoblock_app/core/monoblock/key_fp.dart';

void main() {
  for (final p in ['1234', '12345678']) {
    final f = fingerprintFrame(p);
    print('$p -> ${f.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}');
  }
  // пустой
  final f = fingerprintFrame('');
  print('empty -> ${f.map((e) => e.toRadixString(16).padLeft(2, '0')).join(' ')}');
}