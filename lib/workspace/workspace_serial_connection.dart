part of 'nauterm_workspace.dart';

class _SerialConnectionDraft {
  const _SerialConnectionDraft({required this.config, this.saveAsHost = false});

  final SerialConnectionConfig config;
  final bool saveAsHost;

  String get serialPort => config.serialPort;
  int get baudRate => config.baudRate;
}

enum _WorkspaceNotificationType { info, error }

class _WorkspaceNotification {
  const _WorkspaceNotification({required this.message, required this.type});

  final String message;
  final _WorkspaceNotificationType type;
}

class _WorkspaceNotificationToast extends StatelessWidget {
  const _WorkspaceNotificationToast({
    required this.notification,
    required this.onDismissed,
  });

  final _WorkspaceNotification notification;
  final VoidCallback onDismissed;

  @override
  Widget build(BuildContext context) {
    final error = notification.type == _WorkspaceNotificationType.error;
    final color = error ? const Color(0xffef4444) : const Color(0xff075e92);
    final textStyle = TextStyle(
      color: _text,
      fontSize: NautermFontSizes.labelLarge,
      fontWeight: NautermFontWeights.medium,
      height: 1.35,
      letterSpacing: 0,
    );
    final textPainter = TextPainter(
      text: TextSpan(text: notification.message, style: textStyle),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: 338);
    final singleLine =
        !notification.message.contains('\n') && !textPainter.didExceedMaxLines;

    return Positioned(
      right: 18,
      top: _topBarHeight + 14,
      child: Material(
        color: Colors.transparent,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          decoration: BoxDecoration(
            color: _card,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: color.withValues(alpha: 0.36)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x1f000000),
                blurRadius: 18,
                offset: Offset(0, 8),
              ),
            ],
          ),
          padding: singleLine
              ? const EdgeInsets.fromLTRB(12, 8, 6, 8)
              : const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: singleLine
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: singleLine ? 0 : 1),
                child: Icon(
                  error
                      ? Icons.error_outline_rounded
                      : Icons.info_outline_rounded,
                  color: color,
                  size: 18,
                ),
              ),
              SizedBox(width: singleLine ? 8 : 10),
              Flexible(child: Text(notification.message, style: textStyle)),
              SizedBox(width: singleLine ? 6 : 8),
              _WorkspaceButton(
                icon: Icons.close_rounded,
                tooltip: tr('common.action.dismiss', fallback: 'Dismiss'),
                size: _WorkspaceControlSize.tiny,
                variant: _WorkspaceButtonVariant.text,
                height: 24,
                minWidth: 24,
                onPressed: onDismissed,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceUpdateToast extends StatelessWidget {
  const _WorkspaceUpdateToast({required this.notice});

  final StartupUpdateNotice notice;

  @override
  Widget build(BuildContext context) {
    final palette = context.nautermPalette;
    final busy =
        notice.phase == StartupUpdatePhase.downloading ||
        notice.phase == StartupUpdatePhase.installing;
    final restart = notice.phase == StartupUpdatePhase.restartRequired;
    final error = notice.phase == StartupUpdatePhase.error;
    final message = switch (notice.phase) {
      StartupUpdatePhase.available => tr(
        'update.startup.available.description',
        fallback: '{appName} {version} is available.',
        args: {'version': notice.version},
      ),
      StartupUpdatePhase.downloading => tr(
        'update.startup.downloading',
        fallback: 'Downloading {appName} {version}...',
        args: {'version': notice.version},
      ),
      StartupUpdatePhase.installing => tr(
        'update.startup.installing',
        fallback: 'Installing {appName} {version}...',
        args: {'version': notice.version},
      ),
      StartupUpdatePhase.restartRequired => tr(
        'update.startup.restartRequired',
        fallback: '{appName} {version} is ready. Restart to finish updating.',
        args: {'version': notice.version},
      ),
      StartupUpdatePhase.installerLaunched => tr(
        'update.startup.installerLaunched',
        fallback: 'The {appName} {version} installer is open.',
        args: {'version': notice.version},
      ),
      StartupUpdatePhase.error => tr(
        'update.startup.error',
        fallback: 'Unable to update {appName} {version}.',
        args: {'version': notice.version},
      ),
    };

    return Positioned(
      right: 18,
      bottom: 66,
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 390,
          constraints: const BoxConstraints(maxWidth: 390),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _card,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: (error ? const Color(0xffef4444) : palette.primary)
                  .withValues(alpha: 0.34),
            ),
            boxShadow: const [
              BoxShadow(
                color: Color(0x26000000),
                blurRadius: 22,
                offset: Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    error ? Icons.error_outline_rounded : Icons.system_update,
                    color: error ? const Color(0xffef4444) : palette.primary,
                    size: 19,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tr(
                            'update.startup.title',
                            fallback: '{appName} update available',
                          ),
                          style: TextStyle(
                            color: _text,
                            fontSize: NautermFontSizes.labelLarge,
                            fontWeight: NautermFontWeights.semibold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          message,
                          style: TextStyle(
                            color: _mutedText,
                            fontSize: NautermFontSizes.labelMedium,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!busy)
                    _WorkspaceButton(
                      icon: LucideIcons.x,
                      tooltip: tr(
                        'settings.update.action.later',
                        fallback: 'Later',
                      ),
                      size: _WorkspaceControlSize.tiny,
                      variant: _WorkspaceButtonVariant.text,
                      height: 24,
                      minWidth: 24,
                      onPressed: notice.onDismiss,
                    ),
                ],
              ),
              if (notice.progress != null) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: notice.progress,
                  minHeight: 3,
                  color: palette.primary,
                  backgroundColor: palette.softOutline,
                  borderRadius: BorderRadius.circular(3),
                ),
              ],
              if (!busy) ...[
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    if (notice.phase == StartupUpdatePhase.available)
                      _WorkspaceTextButton(
                        label: tr(
                          'update.startup.action.skip',
                          fallback: 'Skip this version',
                        ),
                        onPressed: notice.onSkip,
                      ),
                    if (notice.phase != StartupUpdatePhase.installerLaunched)
                      _WorkspaceTextButton(
                        label: tr(
                          restart
                              ? 'settings.update.action.restart'
                              : 'update.startup.action.update',
                          fallback: restart ? 'Restart {appName}' : 'Update',
                          args: const {'appName': 'Nauterm'},
                        ),
                        primary: true,
                        onPressed: notice.onUpdate,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkspaceTextButton extends StatelessWidget {
  const _WorkspaceTextButton({
    required this.label,
    required this.onPressed,
    this.primary = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final palette = context.nautermPalette;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: primary ? Colors.white : _mutedText,
        backgroundColor: primary ? palette.primary : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(7),
          side: primary
              ? BorderSide.none
              : BorderSide(color: palette.softOutline),
        ),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: NautermFontSizes.labelMedium,
          fontWeight: NautermFontWeights.medium,
        ),
      ),
    );
  }
}

class _SerialConnectionPage extends StatefulWidget {
  const _SerialConnectionPage({
    super.key,
    required this.allowSave,
    required this.onConnect,
    required this.onCloseRequested,
  });

  final bool allowSave;
  final ValueChanged<_SerialConnectionDraft> onConnect;
  final VoidCallback onCloseRequested;

  @override
  State<_SerialConnectionPage> createState() => _SerialConnectionPageState();
}

class _SerialConnectionPageState extends State<_SerialConnectionPage> {
  late final _SerialConnectionFormController _form;
  bool _advanced = false;

  @override
  void initState() {
    super.initState();
    _form = _SerialConnectionFormController(requirePortSelection: true);
    unawaited(_form.refreshPorts());
  }

  @override
  void dispose() {
    _form.dispose();
    super.dispose();
  }

  void _connect({bool saveAsHost = false}) {
    final config = _form.readConfig();
    if (config != null) {
      widget.onConnect(
        _SerialConnectionDraft(config: config, saveAsHost: saveAsHost),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = context.tr('common.label.serial', fallback: 'Serial');
    return _ConnectionPageViewport(
      child: ListenableBuilder(
        listenable: _form,
        builder: (context, _) {
          const size = _WorkspaceControlSize.large;
          return _ConnectionPagePanel(
            title: title,
            subtitle: '',
            leading: _BrandIcon(
              icon: LucideIcons.usb,
              color: const Color(0xff383e51),
              name: title,
            ),
            progress: const _ConnectionProgress(
              icons: [LucideIcons.settings, LucideIcons.squareTerminal],
              reachedStep: 0,
            ),
            body: SingleChildScrollView(
              key: const ValueKey('serial-connection-scrollable'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SerialPortField(controller: _form, size: size),
                  if (_form.loadingPorts ||
                      _form.portListError != null ||
                      _form.ports.isEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      _form.portListError ??
                          context.tr(
                            _form.loadingPorts
                                ? 'workspace.serial.scanning'
                                : 'workspace.serial.empty.description',
                          ),
                      style: _connectionBodyStyle.copyWith(
                        color: _form.portListError == null
                            ? _mutedText
                            : const Color(0xffef4444),
                        fontSize: NautermFontSizes.labelMedium,
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  _SerialBaudRateField(controller: _form, size: size),
                  const SizedBox(height: 20),
                  _SerialAdvancedFields(
                    controller: _form,
                    size: size,
                    expanded: _advanced,
                    onToggle: () => setState(() => _advanced = !_advanced),
                  ),
                  if (_form.error case final error?) ...[
                    const SizedBox(height: 8),
                    Text(
                      error,
                      style: _connectionBodyStyle.copyWith(
                        color: const Color(0xffef4444),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            footer: Row(
              children: [
                _ConnectionButton(
                  label: context.tr('common.action.close', fallback: 'Close'),
                  onPressed: widget.onCloseRequested,
                ),
                const Spacer(),
                _ConnectionButton(
                  label: context.tr(
                    'common.action.connect',
                    fallback: 'Connect',
                  ),
                  primary: true,
                  shape: widget.allowSave
                      ? const RoundedRectangleBorder(
                          borderRadius: BorderRadius.horizontal(
                            left: Radius.circular(8),
                          ),
                        )
                      : null,
                  onPressed: _form.canConnect ? _connect : null,
                ),
                if (widget.allowSave) ...[
                  const SizedBox(width: 2),
                  _AuthenticationContinueMenuButton(
                    enabled: _form.canConnect,
                    saveIsSelected: false,
                    saveLabel: context.tr(
                      'workspace.label.connectSave',
                      fallback: 'Connect & Save',
                    ),
                    onSelected: (save) => _connect(saveAsHost: save),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SerialAdvancedFields extends StatelessWidget {
  const _SerialAdvancedFields({
    required this.controller,
    required this.size,
    required this.expanded,
    required this.onToggle,
  });

  final _SerialConnectionFormController controller;
  final _WorkspaceControlSize size;
  final bool expanded;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);

    return Material(
      color: _card,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: expanded,
            child: InkWell(
              key: const ValueKey('serial-connection-advanced'),
              onTap: onToggle,
              hoverColor: expanded ? Colors.transparent : null,
              highlightColor: expanded ? Colors.transparent : null,
              splashFactory: expanded ? NoSplash.splashFactory : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.tr(
                          'workspace.label.advanced',
                          fallback: 'Advanced',
                        ),
                        style: _connectionBodyStyle.copyWith(
                          fontWeight: NautermFontWeights.medium,
                        ),
                      ),
                    ),
                    AnimatedRotation(
                      turns: expanded ? 0.25 : 0,
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        LucideIcons.chevronRight,
                        size: 15,
                        color: _text,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ClipRect(
            child: AnimatedAlign(
              key: const ValueKey('serial-connection-advanced-body'),
              duration: duration,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              heightFactor: expanded ? 1 : 0,
              child: ExcludeFocus(
                excluding: !expanded,
                child: ExcludeSemantics(
                  excluding: !expanded,
                  child: IgnorePointer(
                    ignoring: !expanded,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _SerialEncodingField(
                            controller: controller,
                            size: size,
                          ),
                          const SizedBox(height: 12),
                          _SerialOptionSegments(controller: controller),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SerialOptionSegments extends StatelessWidget {
  const _SerialOptionSegments({required this.controller});

  final _SerialConnectionFormController controller;

  @override
  Widget build(BuildContext context) {
    Widget segment<T>(
      String label,
      T value,
      List<T> values,
      Map<T, String> labels,
      ValueChanged<T> onChanged,
    ) => Column(
      key: ValueKey('serial-option:$label'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: _connectionBodyStyle.copyWith(
            fontSize: NautermFontSizes.labelMedium,
          ),
        ),
        const SizedBox(height: 4),
        _WorkspaceSegmentedControl<T>(
          value: value,
          values: values,
          labels: labels,
          onChanged: onChanged,
          fontWeight: NautermFontWeights.regular,
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        segment(
          context.tr('workspace.label.dataBits', fallback: 'Data Bits'),
          controller.dataBits,
          const [8, 7, 6, 5],
          const {},
          (value) => controller.updateOptions(dataBits: value),
        ),
        const SizedBox(height: 12),
        segment(
          context.tr('workspace.label.stopBits', fallback: 'Stop Bits'),
          controller.stopBits,
          const [1, 2],
          const {},
          (value) => controller.updateOptions(stopBits: value),
        ),
        const SizedBox(height: 12),
        segment(
          context.tr('workspace.label.flowControl', fallback: 'Flow Control'),
          controller.flowControl,
          SerialFlowControl.values,
          {
            for (final mode in SerialFlowControl.values)
              mode: mode == SerialFlowControl.none
                  ? tr('common.label.none', fallback: 'None')
                  : mode.label,
          },
          (value) => controller.updateOptions(flowControl: value),
        ),
        const SizedBox(height: 12),
        segment(
          context.tr('common.label.parity', fallback: 'Parity'),
          controller.parity,
          const [SerialParity.none, SerialParity.odd, SerialParity.even],
          {
            SerialParity.none: tr('common.label.none', fallback: 'None'),
            SerialParity.odd: tr('common.label.odd', fallback: 'Odd'),
            SerialParity.even: tr('common.label.even', fallback: 'Even'),
          },
          (value) => controller.updateOptions(parity: value),
        ),
      ],
    );
  }
}

class _SerialConnectionFormController extends ChangeNotifier {
  _SerialConnectionFormController({
    SerialConnectionConfig? initialConfig,
    bool requirePortSelection = false,
  }) : portController = TextEditingController(
         text:
             initialConfig?.serialPort ??
             (requirePortSelection ? '' : _defaultSerialPort()),
       ),
       baudController = TextEditingController(
         text: '${initialConfig?.baudRate ?? 115200}',
       ),
       dataBits = initialConfig?.dataBits ?? 8,
       parity = initialConfig?.parity ?? SerialParity.none,
       stopBits = initialConfig?.stopBits ?? 1,
       flowControl = initialConfig?.flowControl ?? SerialFlowControl.none,
       encoding = initialConfig?.encoding ?? defaultHostEncoding,
       _selectDiscoveredPort = initialConfig == null && !requirePortSelection {
    portController.addListener(notifyListeners);
    baudController.addListener(notifyListeners);
  }

  final TextEditingController portController;
  final TextEditingController baudController;
  final bool _selectDiscoveredPort;
  List<SerialPortInfo> ports = const [];
  bool loadingPorts = false;
  String? portListError;
  String? error;
  int dataBits;
  SerialParity parity;
  int stopBits;
  SerialFlowControl flowControl;
  String encoding;
  bool _disposed = false;

  bool get canConnect {
    final port = portController.text.trim();
    final baud = int.tryParse(baudController.text.trim());
    return port.isNotEmpty &&
        !port.contains('\u0000') &&
        baud != null &&
        baud > 0 &&
        baud <= 0xffffffff;
  }

  void updateOptions({
    int? dataBits,
    SerialParity? parity,
    int? stopBits,
    SerialFlowControl? flowControl,
    String? encoding,
  }) {
    this.dataBits = dataBits ?? this.dataBits;
    this.parity = parity ?? this.parity;
    this.stopBits = stopBits ?? this.stopBits;
    this.flowControl = flowControl ?? this.flowControl;
    this.encoding = encoding ?? this.encoding;
    notifyListeners();
  }

  Future<void> refreshPorts() async {
    if (loadingPorts || _disposed) return;
    loadingPorts = true;
    portListError = null;
    notifyListeners();
    try {
      final detected = await Future<List<SerialPortInfo>>(
        NativeTerminalDriver.listSerialPorts,
      );
      if (_disposed) return;
      ports = detected;
      loadingPorts = false;
      final currentPort = portController.text.trim();
      if (_selectDiscoveredPort &&
          detected.isNotEmpty &&
          (currentPort.isEmpty || currentPort == _defaultSerialPort())) {
        portController.text = detected.first.path;
      }
    } on Object catch (error) {
      if (_disposed) return;
      ports = const [];
      loadingPorts = false;
      portListError = 'Unable to enumerate serial devices: $error';
    }
    notifyListeners();
  }

  SerialConnectionConfig? readConfig() {
    try {
      final config = SerialConnectionConfig.fromHostConfig(
        serialPort: portController.text.trim(),
        baudRate: int.tryParse(baudController.text.trim()) ?? 0,
        config: {
          'serial': {
            'data_bits': dataBits,
            'stop_bits': stopBits,
            'parity': parity.name,
            'flow_control': flowControl.storageValue,
            'encoding': encoding,
          },
        },
      );
      error = null;
      notifyListeners();
      return config;
    } on FormatException {
      error = tr(
        'workspace.serial.invalidSettings',
        fallback: 'Enter a serial port and a valid positive baud rate.',
      );
      notifyListeners();
      return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    portController.removeListener(notifyListeners);
    baudController.removeListener(notifyListeners);
    portController.dispose();
    baudController.dispose();
    super.dispose();
  }
}

class _SerialPortField extends StatelessWidget {
  const _SerialPortField({
    required this.controller,
    this.size = _WorkspaceControlSize.large,
  });

  final _SerialConnectionFormController controller;
  final _WorkspaceControlSize size;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: _WorkspaceSelect<String>(
            label: tr('workspace.label.serialPort', fallback: 'Serial Port'),
            value: controller.portController.text.trim(),
            size: size,
            editable: true,
            clearable: true,
            inputController: controller.portController,
            items: [
              for (final port in controller.ports)
                DropdownMenuItem<String>(
                  value: port.path,
                  child: Text(port.label),
                ),
            ],
            onChanged: (value) {
              if (value != null) controller.portController.text = value;
            },
          ),
        ),
        SizedBox(width: 8),
        _WorkspaceButton(
          icon: Icons.refresh_rounded,
          size: size,
          height: size.inputHeight,
          minWidth: size.inputHeight,
          tooltip: tr(
            'workspace.label.refreshSerialDevices',
            fallback: 'Refresh serial devices',
          ),
          onPressed: controller.loadingPorts ? null : controller.refreshPorts,
        ),
      ],
    ),
  );
}

class _SerialBaudRateField extends StatelessWidget {
  const _SerialBaudRateField({required this.controller, required this.size});

  final _SerialConnectionFormController controller;
  final _WorkspaceControlSize size;

  @override
  Widget build(BuildContext context) => _WorkspaceSelect<int>(
    label: tr('workspace.label.baudRate', fallback: 'Baud Rate'),
    value: int.tryParse(controller.baudController.text.trim()) ?? 0,
    size: size,
    editable: true,
    clearable: true,
    inputController: controller.baudController,
    items: [
      for (final rate in _commonSerialBaudRates)
        DropdownMenuItem<int>(value: rate, child: Text('$rate')),
    ],
    onChanged: (value) {
      if (value != null) controller.baudController.text = '$value';
    },
  );
}

class _SerialEncodingField extends StatelessWidget {
  const _SerialEncodingField({required this.controller, required this.size});

  final _SerialConnectionFormController controller;
  final _WorkspaceControlSize size;

  @override
  Widget build(BuildContext context) => _WorkspaceSelect<String>(
    label: context.tr('common.label.encoding', fallback: 'Encoding'),
    value: _normalizeHostEncoding(controller.encoding),
    size: size,
    items: [
      for (final encoding in _hostEncodingOptions)
        DropdownMenuItem(value: encoding, child: Text(encoding)),
    ],
    onChanged: (encoding) => controller.updateOptions(encoding: encoding),
  );
}

class _SerialConnectionFields extends StatelessWidget {
  const _SerialConnectionFields({required this.controller, this.fieldGap = 12});

  final _SerialConnectionFormController controller;
  final double fieldGap;
  static const _size = _WorkspaceControlSize.large;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (controller.loadingPorts ||
              controller.portListError != null ||
              controller.ports.isEmpty) ...[
            Text(
              controller.loadingPorts
                  ? context.tr('workspace.serial.scanning')
                  : controller.portListError ??
                        context.tr('workspace.serial.empty.description'),
              style: TextStyle(
                color: controller.portListError == null
                    ? _mutedText
                    : const Color(0xffef4444),
                fontSize: NautermFontSizes.labelMedium,
                fontWeight: NautermFontWeights.medium,
                letterSpacing: 0,
              ),
            ),
            SizedBox(height: fieldGap),
          ],
          _SerialBaudRateField(controller: controller, size: _size),
          SizedBox(height: fieldGap),
          _SerialEncodingField(controller: controller, size: _size),
          SizedBox(height: fieldGap),
          _SerialOptionSegments(controller: controller),
          if (controller.error != null) ...[
            SizedBox(height: fieldGap),
            Text(
              controller.error!,
              style: TextStyle(
                color: Color(0xffef4444),
                fontSize: NautermFontSizes.labelMedium,
                fontWeight: NautermFontWeights.medium,
                letterSpacing: 0,
              ),
            ),
          ],
        ],
      );
    },
  );
}

const List<int> _commonSerialBaudRates = [
  1200,
  2400,
  4800,
  9600,
  19200,
  38400,
  57600,
  115200,
  230400,
];

String _defaultSerialPort() {
  if (io.Platform.isWindows) {
    return 'COM1';
  }
  if (io.Platform.isMacOS) {
    return '/dev/cu.usbserial';
  }
  return '/dev/ttyUSB0';
}

String _workspaceDataLoadNotification(Object error) {
  final text = error.toString();
  if (text.contains('unsupported') && text.contains('database schema')) {
    return 'Workspace database uses an unsupported schema. Reset the local database.';
  }
  return 'Failed to load workspace data.';
}
