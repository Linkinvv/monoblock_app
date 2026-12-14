import 'dart:typed_data';

import 'protocol.dart';

/// Постройка сессии записи моноблока (байт-структурно NodeTool) — порт из
/// C:\neiro\shifr\nt_session.py.

/// Кодировка счётчика: 0x40 | (ctr & 0x3F).
int ctrVal(int ctr) => 0x40 | (ctr & 0x3F);

/// Хвост кадра: [счётчик][crc7(fr[1:])][FF][00].
List<int> _fill(List<int> fr, int ctr) {
  fr.add(ctrVal(ctr));
  fr.add(crc7(fr.sublist(1)));
  fr.addAll([0xFF, 0x00]);
  return fr;
}

Uint8List buildReadRecord(int seq, List<int> recId, List<int> dst, List<int> src) {
  final fr = <int>[0xFF, 0x87, seq & 0xFF, 0x0B];
  fr.addAll(dst);
  fr.addAll(src);
  fr.addAll([0x00, 0x2D]);
  fr.addAll(recId);
  fr.addAll([0x20, 0x00]);
  fr.add(crc7(fr.sublist(1)));
  fr.addAll([0xFF, 0x00]);
  return Uint8List.fromList(fr);
}

Uint8List buildRecordWrite(int seq, List<int> recId, List<int> desc4,
    List<int> dst, List<int> src, List<int> body40, {int extra = 0x42}) {
  final fr = <int>[0xFF, 0x87, seq & 0xFF, 0x37];
  fr.addAll(dst);
  fr.addAll(src);
  fr.addAll([0x00, 0x2D]);
  fr.addAll(recId);
  fr.addAll([0x20, 0x01]);
  fr.addAll(desc4);
  fr.addAll(body40);
  fr.add(extra);
  fr.add(crc7(fr.sublist(1)));
  fr.addAll([0xFF, 0x00]);
  return Uint8List.fromList(fr);
}

Uint8List buildWrite(int seq, List<int> recId, List<int> desc, List<int> dst,
    List<int> src, List<int> body, int ctr) {
  return buildRecordWrite(seq, recId, desc, dst, src, body, extra: ctrVal(ctr));
}

Uint8List buildReadback(int seq, List<int> dst, List<int> src, List<int> recId, int ctr) {
  final fr = <int>[0xFF, 0x87, seq & 0xFF, 0x17];
  fr.addAll(dst);
  fr.addAll(src);
  fr.addAll([0x00, 0x2D]);
  fr.addAll(recId);
  fr.addAll([0x08, 0x01]);
  fr.addAll(List.filled(12, 0x3F));
  return Uint8List.fromList(_fill(fr, ctr));
}

Uint8List buildKeyFrame(int seq, List<int> dst, List<int> src, List<int> blob9, int ctr) {
  if (blob9.length != 9) throw ArgumentError('отпечаток должен быть 9 байт');
  final fr = <int>[0xFF, 0x87, seq & 0xFF, 0x17];
  fr.addAll(dst);
  fr.addAll(src);
  fr.addAll([0x00, 0x2D, 0x38, 0x0C, 0x08, 0x01]);
  fr.addAll(List.filled(12, 0x3F));
  fr.add(0x13);
  fr.addAll(dst);
  fr.addAll(src);
  fr.addAll([0x00, 0x2D, 0x2C, 0x0A, 0x04, 0x01]);
  fr.addAll(blob9);
  fr.addAll(dst);
  fr.addAll(src);
  fr.addAll([0x00, 0x2D, 0x00, 0x0D, 0x01, 0x01, 0x01, 0x00, 0x00, 0x00]);
  return Uint8List.fromList(_fill(fr, ctr));
}

/// Кадр записи PPPoE-логина/пароля (формат заводского кадра: для 8 символов 30 байт).
Uint8List buildCredFrame(
    int seq, List<int> recId, String value, List<int> dst, List<int> src, int ctr) {
  final fr = <int>[0xFF, 0x87, seq & 0xFF, 0x17];
  fr.addAll(dst);
  fr.addAll(src);
  fr.addAll([0x00, 0x2D, ...recId, (value.length + 1) & 0xFF, 0x01]);
  fr.addAll(pack6Str(value));
  fr.add(0x00);
  return Uint8List.fromList(_fill(fr, ctr));
}

/// Кадр типа соединения (реплей реального кадра NodeTool с дампа com_capture_*).
/// 64 байта: маркер `00 0d 01 01 <T>` на idx33, head 3f×12, а tail —
/// запись логина PPPoE `0d 0d <len+1> 01 <pack6(login)> 00`.
/// connType: 0=DHCP, 1=Static, 2=PPPoE. Хвост добавляет ctrVal(crc-байт) + crc7.
Uint8List buildConnTypeFrame(
    int seq, List<int> dst, List<int> src, int connType, String login, int ctr) {
  final t = connType & 0xFF;
  final fr = <int>[0xFF, 0x87, seq & 0xFF, 0x17];
  fr.addAll(dst);
  fr.addAll(src);
  // head: 38 0c 08 01 + 12×3F + 0f (в реальном кадре ровно 12 байт 3F)
  fr.addAll([0x00, 0x2D, 0x38, 0x0C, 0x08, 0x01]);
  fr.addAll(List.filled(12, 0x3F));
  fr.add(0x0F);
  fr.addAll(dst);
  fr.addAll(src);
  // подзапись типа
  fr.addAll([0x00, 0x2D, 0x00, 0x0D, 0x01, 0x01, t, 0x00, 0x00, 0x00]);
  fr.add(0x13);
  fr.addAll(dst);
  fr.addAll(src);
  // подзапись логина PPPoE
  fr.addAll([0x00, 0x2D, 0x0D, 0x0D, (login.length + 1) & 0xFF, 0x01]);
  fr.addAll(pack6Str(login));
  fr.add(0x00);
  return Uint8List.fromList(_fill(fr, ctr));
}

/// commit ff 87 seq crc7(87,seq) ff 00 (6 б).
Uint8List buildCommit(int seq) => Uint8List.fromList([
      0xFF, 0x87, seq & 0xFF, crc7([0x87, seq & 0xFF]), 0xFF, 0x00,
    ]);

/// finish ff 87 08 dst src 00 27 00 crc7(кадр[1:-3]) ff 00 (13 б).
Uint8List buildFinish(List<int> dst, List<int> src) {
  final fr = <int>[0xFF, 0x87, 0x08];
  fr.addAll(dst);
  fr.addAll(src);
  fr.addAll([0x00, 0x27, 0x00]);
  fr.add(crc7(fr.sublist(1)));
  fr.addAll([0xFF, 0x00]);
  return Uint8List.fromList(fr);
}

/// Параметры, которые NodeTool пишет при сохранении (текущие значения устройства).
const Map<int, List<int>> ntParamData = {
  0x0B: [0x30, 0x00, 0x03], // sound_sens=3
  0x0C: [0x20, 0x02, 0x03], // volume=10
  0x13: [0x0A, 0x00, 0x03], // restart_wait=0
  0x14: [0x00, 0x10, 0x07], // ack_timeout=10
  0x15: [0x00, 0x14, 0x03], // max_retries=5
  0x16: [0x00, 0x28, 0x03], // autodog=10
  0x17: [0x1E, 0x00, 0x03], // keepalive=60
};

/// Строки каталога, считываемые после записей (16 шт, 380c НЕ включается).
const List<List<int>> ntReadbackRids = [
  [0x24, 0x0A], [0x00, 0x0B], [0x08, 0x0B], [0x10, 0x0B], [0x18, 0x0B],
  [0x20, 0x0B], [0x28, 0x0B], [0x30, 0x0B], [0x38, 0x0B], [0x00, 0x0C],
  [0x08, 0x0C], [0x10, 0x0C], [0x18, 0x0C], [0x20, 0x0C], [0x28, 0x0C],
  [0x30, 0x0C],
];

/// Два параметрных кадра 0x0B (5+2 блока). Счётчика не несут. Возвращает
/// (frames, конечный seq).
(List<Uint8List>, int) buildParamFrames(
    List<int> dst, List<int> src, int seq0, Map<int, List<int>> data) {
  final out = <Uint8List>[];
  var seq = seq0;
  for (final chunk in [ParamOrder.sublist(0, 5), ParamOrder.sublist(5, 7)]) {
    final fr = <int>[0xFF, 0x87, seq & 0xFF, 0x0B];
    for (final a in chunk) {
      fr.addAll(dst);
      fr.addAll(src);
      fr.addAll([0x00, 0x2A, a]);
      fr.addAll(data[a]!);
    }
    fr.add(crc7(fr.sublist(1)));
    fr.addAll([0xFF, 0x00]);
    out.add(Uint8List.fromList(fr));
    seq = (seq + 1) & 0xFF;
  }
  return (out, seq);
}