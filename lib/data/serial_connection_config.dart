enum SerialParity { none, even, odd }

enum SerialFlowControl {
  none('none', 'none'),
  rtsCts('rts_cts', 'RTS/CTS'),
  xonXoff('xon_xoff', 'XON/XOFF');

  const SerialFlowControl(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static SerialFlowControl fromStorage(Object? value) => switch (value) {
    null || 'none' => none,
    'rts_cts' || 'hardware' => rtsCts,
    'xon_xoff' || 'software' => xonXoff,
    _ => throw const FormatException('Invalid serial flow control.'),
  };
}

class SerialConnectionConfig {
  const SerialConnectionConfig({
    required this.serialPort,
    required this.baudRate,
    this.dataBits = 8,
    this.parity = SerialParity.none,
    this.stopBits = 1,
    this.flowControl = SerialFlowControl.none,
    this.encoding = 'UTF-8',
  });

  factory SerialConnectionConfig.fromHostConfig({
    required String serialPort,
    required int baudRate,
    required Map<String, Object?> config,
  }) {
    final options = config['serial'];
    if (options != null && options is! Map) {
      throw const FormatException('Serial config must be an object.');
    }
    final json = options is Map ? options : const <String, Object?>{};
    final dataBits = json['data_bits'] ?? 8;
    final stopBits = json['stop_bits'] ?? 1;
    final parity = json['parity'] ?? 'none';
    if (serialPort.trim().isEmpty ||
        baudRate <= 0 ||
        baudRate > 0xffffffff ||
        serialPort.contains('\u0000') ||
        dataBits is! int ||
        dataBits < 5 ||
        dataBits > 8 ||
        stopBits is! int ||
        (stopBits != 1 && stopBits != 2)) {
      throw const FormatException('Invalid serial connection settings.');
    }
    return SerialConnectionConfig(
      serialPort: serialPort,
      baudRate: baudRate,
      dataBits: dataBits,
      stopBits: stopBits,
      parity: SerialParity.values.firstWhere(
        (value) => value.name == parity,
        orElse: () => throw const FormatException('Invalid serial parity.'),
      ),
      flowControl: SerialFlowControl.fromStorage(json['flow_control']),
      encoding: json['encoding'] is String
          ? json['encoding'] as String
          : 'UTF-8',
    );
  }

  Map<String, Object?> mergeHostConfig(Map<String, Object?> config) => {
    ...config,
    'serial': {
      if (config['serial'] case final Map options)
        ...Map<String, Object?>.from(options),
      'data_bits': dataBits,
      'parity': parity.name,
      'stop_bits': stopBits,
      'flow_control': flowControl.storageValue,
      'encoding': encoding,
    },
  };

  final String serialPort;
  final int baudRate;
  final int dataBits;
  final SerialParity parity;
  final int stopBits;
  final SerialFlowControl flowControl;
  final String encoding;

  String get framingLabel {
    final parityLabel = switch (parity) {
      SerialParity.none => 'N',
      SerialParity.even => 'E',
      SerialParity.odd => 'O',
    };
    return '$dataBits$parityLabel$stopBits';
  }

  String get flowControlLabel => flowControl.label;

  String get summary => '$baudRate baud, $framingLabel, flow $flowControlLabel';
}
