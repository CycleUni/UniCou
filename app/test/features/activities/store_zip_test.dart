import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/activities/question_import.dart';
import 'package:unicou_app/features/activities/store_zip.dart';

void main() {
  test('storeZip writes valid stored entries, UTF-8 names, CRC-32, and offsets', () {
    final f1Bytes = Uint8List.fromList(utf8.encode('123456789'));
    final f2Bytes = Uint8List.fromList([1, 2, 3, 4]);
    const f1Name = 'crc.txt';
    const f2Name = '題目一.xlsx';

    final zip = storeZip([(name: f1Name, bytes: f1Bytes), (name: f2Name, bytes: f2Bytes)]);
    final bd = ByteData.sublistView(zip);

    final f1NameBytes = utf8.encode(f1Name);
    final f2NameBytes = utf8.encode(f2Name);

    // Local header 1 at offset 0.
    expect(bd.getUint32(0, Endian.little), 0x04034B50);
    expect(bd.getUint16(6, Endian.little), 0x0800);
    expect(bd.getUint16(8, Endian.little), 0);
    expect(bd.getUint16(12, Endian.little), 0x0021);
    expect(bd.getUint32(14, Endian.little), 0xCBF43926);
    expect(bd.getUint32(18, Endian.little), f1Bytes.length);
    expect(bd.getUint32(22, Endian.little), f1Bytes.length);
    expect(bd.getUint16(26, Endian.little), f1NameBytes.length);
    expect(zip.sublist(30, 30 + f1NameBytes.length), f1NameBytes);
    expect(zip.sublist(30 + f1NameBytes.length, 30 + f1NameBytes.length + f1Bytes.length), f1Bytes);

    // Local header 2 right after entry 1.
    final offset2 = 30 + f1NameBytes.length + f1Bytes.length;
    expect(bd.getUint32(offset2, Endian.little), 0x04034B50);
    expect(bd.getUint16(offset2 + 6, Endian.little), 0x0800);
    expect(bd.getUint16(offset2 + 8, Endian.little), 0);
    expect(bd.getUint32(offset2 + 18, Endian.little), f2Bytes.length);
    expect(bd.getUint16(offset2 + 26, Endian.little), f2NameBytes.length);
    expect(zip.sublist(offset2 + 30, offset2 + 30 + f2NameBytes.length), f2NameBytes);
    expect(zip.sublist(offset2 + 30 + f2NameBytes.length, offset2 + 30 + f2NameBytes.length + f2Bytes.length), f2Bytes);

    // Central directory right after entry 2.
    final cdOffset = offset2 + 30 + f2NameBytes.length + f2Bytes.length;
    expect(bd.getUint32(cdOffset, Endian.little), 0x02014B50);
    expect(bd.getUint16(cdOffset + 8, Endian.little), 0x0800);
    expect(bd.getUint32(cdOffset + 16, Endian.little), 0xCBF43926);
    expect(bd.getUint32(cdOffset + 42, Endian.little), 0);

    final cdOffset2 = cdOffset + 46 + f1NameBytes.length;
    expect(bd.getUint32(cdOffset2, Endian.little), 0x02014B50);
    expect(bd.getUint16(cdOffset2 + 8, Endian.little), 0x0800);
    expect(bd.getUint32(cdOffset2 + 42, Endian.little), offset2);

    // EOCD at the end.
    final eocdOffset = cdOffset2 + 46 + f2NameBytes.length;
    expect(eocdOffset + 22, zip.length);
    expect(bd.getUint32(eocdOffset, Endian.little), 0x06054B50);
    expect(bd.getUint16(eocdOffset + 8, Endian.little), 2);
    expect(bd.getUint16(eocdOffset + 10, Endian.little), 2);
    expect(bd.getUint32(eocdOffset + 12, Endian.little), eocdOffset - cdOffset);
    expect(bd.getUint32(eocdOffset + 16, Endian.little), cdOffset);
  });

  test('storeZip is deterministic for the same input', () {
    final files = [
      (name: 'a.csv', bytes: Uint8List.fromList([10, 20])),
      (name: '中文.xlsx', bytes: Uint8List.fromList([30, 40, 50])),
    ];
    expect(storeZip(files), equals(storeZip(files)));
  });

  test('PickedSheet.bundle deduplicates filenames case-insensitively and avoids taken names', () {
    final bundle = PickedSheet.bundle([
      PickedSheet('Q.xlsx', Uint8List.fromList([1])),
      PickedSheet('q (2).xlsx', Uint8List.fromList([2])),
      PickedSheet('q.xlsx', Uint8List.fromList([3])),
      PickedSheet('Q.xlsx', Uint8List.fromList([4])),
    ]);
    expect(bundle.name, '');
    expect(bundle.fileCount, 4);
    expect(bundle.mime, 'application/zip');

    // Read entry names from the central directory.
    final bd = ByteData.sublistView(bundle.bytes);
    final eocdOffset = bundle.bytes.length - 22;
    expect(bd.getUint32(eocdOffset, Endian.little), 0x06054B50);
    var pos = bd.getUint32(eocdOffset + 16, Endian.little);
    final names = <String>[];
    for (var i = 0; i < 4; i++) {
      expect(bd.getUint32(pos, Endian.little), 0x02014B50);
      final nameLen = bd.getUint16(pos + 28, Endian.little);
      names.add(utf8.decode(bundle.bytes.sublist(pos + 46, pos + 46 + nameLen)));
      pos += 46 + nameLen;
    }
    expect(names, ['Q.xlsx', 'q (2).xlsx', 'q (3).xlsx', 'Q (4).xlsx']);
  });
}
