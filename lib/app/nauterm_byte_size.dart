const kibibyte = 1024;
const mebibyte = kibibyte * kibibyte;
const gibibyte = mebibyte * kibibyte;

/// Formats a byte count in IEC binary units, with at most one decimal place.
String formatByteSize(int bytes) {
  if (bytes < kibibyte) return '$bytes B';

  const units = ['KiB', 'MiB', 'GiB', 'TiB', 'PiB', 'EiB'];
  var value = bytes / kibibyte;
  var unit = 0;
  while (value >= kibibyte && unit < units.length - 1) {
    value /= kibibyte;
    unit++;
  }

  final tenths = (value * 10).round();
  if (tenths == kibibyte * 10 && unit < units.length - 1) {
    return '1 ${units[unit + 1]}';
  }
  final whole = tenths ~/ 10;
  final fraction = tenths % 10;
  final amount = fraction == 0 ? '$whole' : '$whole.$fraction';
  return '$amount ${units[unit]}';
}
