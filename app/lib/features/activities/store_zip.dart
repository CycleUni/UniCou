import 'dart:convert';
import 'dart:typed_data';

const _dosTime = 0x0000;
const _dosDate = 0x0021; // 1980-01-01
const _utf8Flag = 0x0800;

final List<int> _crcTable = List<int>.generate(256, (i) {
  var c = i;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
  }
  return c & 0xFFFFFFFF;
}, growable: false);

/// IEEE 802.3 CRC-32, masked to 32 bits for Flutter web.
int crc32(Uint8List bytes) {
  var c = 0xFFFFFFFF;
  for (var i = 0; i < bytes.length; i++) {
    c = _crcTable[(c ^ bytes[i]) & 0xFF] ^ (c >>> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// Deterministic ZIP archive writer using method 0 (stored), UTF-8 filenames (flag 0x0800),
/// and fixed DOS date 1980-01-01. Uses 32-bit-safe arithmetic for Flutter web.
Uint8List storeZip(List<({String name, Uint8List bytes})> files) {
  final out = BytesBuilder(copy: false);
  final central = BytesBuilder(copy: false);
  var offset = 0;

  for (final file in files) {
    final nameBytes = Uint8List.fromList(utf8.encode(file.name));
    final data = file.bytes;
    final crc = crc32(data);
    final size = data.length;

    final local = ByteData(30)
      ..setUint32(0, 0x04034B50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, _utf8Flag, Endian.little)
      ..setUint16(8, 0, Endian.little)
      ..setUint16(10, _dosTime, Endian.little)
      ..setUint16(12, _dosDate, Endian.little)
      ..setUint32(14, crc, Endian.little)
      ..setUint32(18, size, Endian.little)
      ..setUint32(22, size, Endian.little)
      ..setUint16(26, nameBytes.length, Endian.little)
      ..setUint16(28, 0, Endian.little);

    out
      ..add(local.buffer.asUint8List())
      ..add(nameBytes)
      ..add(data);

    final cd = ByteData(46)
      ..setUint32(0, 0x02014B50, Endian.little)
      ..setUint16(4, 20, Endian.little)
      ..setUint16(6, 20, Endian.little)
      ..setUint16(8, _utf8Flag, Endian.little)
      ..setUint16(10, 0, Endian.little)
      ..setUint16(12, _dosTime, Endian.little)
      ..setUint16(14, _dosDate, Endian.little)
      ..setUint32(16, crc, Endian.little)
      ..setUint32(20, size, Endian.little)
      ..setUint32(24, size, Endian.little)
      ..setUint16(28, nameBytes.length, Endian.little)
      ..setUint16(30, 0, Endian.little)
      ..setUint16(32, 0, Endian.little)
      ..setUint16(34, 0, Endian.little)
      ..setUint16(36, 0, Endian.little)
      ..setUint32(38, 0, Endian.little)
      ..setUint32(42, offset, Endian.little);

    central
      ..add(cd.buffer.asUint8List())
      ..add(nameBytes);

    offset += 30 + nameBytes.length + size;
  }

  final centralBytes = central.takeBytes();
  final eocd = ByteData(22)
    ..setUint32(0, 0x06054B50, Endian.little)
    ..setUint16(4, 0, Endian.little)
    ..setUint16(6, 0, Endian.little)
    ..setUint16(8, files.length, Endian.little)
    ..setUint16(10, files.length, Endian.little)
    ..setUint32(12, centralBytes.length, Endian.little)
    ..setUint32(16, offset, Endian.little)
    ..setUint16(20, 0, Endian.little);

  out
    ..add(centralBytes)
    ..add(eocd.buffer.asUint8List());
  return out.takeBytes();
}
