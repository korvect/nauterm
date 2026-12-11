import 'package:flutter_test/flutter_test.dart';
import 'package:nauterm/app/nauterm_byte_size.dart';

void main() {
  test('formats IEC units with at most one decimal', () {
    const examples = {
      0: '0 B',
      1023: '1023 B',
      1024: '1 KiB',
      1280: '1.3 KiB',
      1536: '1.5 KiB',
      mebibyte - 1: '1 MiB',
      mebibyte: '1 MiB',
      gibibyte: '1 GiB',
      gibibyte * kibibyte: '1 TiB',
    };
    for (final MapEntry(key: bytes, value: expected) in examples.entries) {
      expect(formatByteSize(bytes), expected);
    }
  });
}
