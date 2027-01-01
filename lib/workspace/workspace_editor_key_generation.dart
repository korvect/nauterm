part of 'nauterm_workspace.dart';

@visibleForTesting
Widget buildKeyEditorForTesting({
  required Future<void> Function(KeyEntry) onSave,
  bool relatedCredential = false,
  bool generate = false,
  KeyEntry? initial,
  Future<({String privateKey, String publicKey})> Function(String passphrase)?
  generateKey,
}) {
  Future<_GeneratedSshKeyPair> generatePair({
    required String type,
    required String comment,
    required String passphrase,
    required String cipher,
    required int rounds,
    int? bits,
  }) async {
    if (generateKey == null) {
      return _generateSshKeyPair(
        type: type,
        comment: comment,
        passphrase: passphrase,
        cipher: cipher,
        rounds: rounds,
        bits: bits,
      );
    }
    final pair = await generateKey(passphrase);
    return _GeneratedSshKeyPair(
      privateKey: pair.privateKey,
      publicKey: pair.publicKey,
    );
  }

  if (generate && !relatedCredential) {
    return _GenerateKeyEditorContent(
      onClose: () {},
      onSave: onSave,
      generateKey: generatePair,
    );
  }
  return _KeyEditorContent(
    request: _KeyEditorRequest(
      initial: initial,
      credentialCreation: relatedCredential,
    ),
    onClose: () {},
    onSave: onSave,
    generateKey: generatePair,
    onDuplicate: (_) {},
    onExportToHost: (_) {},
    onExportToFile: (_) {},
    onDelete: (_) {},
  );
}

class _GenerateKeyEditorContent extends StatefulWidget {
  const _GenerateKeyEditorContent({
    required this.onClose,
    required this.onSave,
    this.generateKey = _generateSshKeyPair,
  });

  final VoidCallback onClose;
  final _SaveGeneratedKey onSave;

  final _SshKeyGenerator generateKey;

  @override
  State<_GenerateKeyEditorContent> createState() =>
      _GenerateKeyEditorContentState();
}

class _GenerateKeyEditorContentState extends State<_GenerateKeyEditorContent>
    with _WorkspaceEditorDraftState<_GenerateKeyEditorContent> {
  @override
  Map<String, _WorkspaceDraftField> get draftFields => {
    'name': _WorkspaceDraftField.text(_nameController),
    'passphrase': _WorkspaceDraftField.text(_passphraseController),
    'keyType': _draftValue(() => _keyType, (value) => _keyType = value),
    'ecdsaBits': _draftValue(() => _ecdsaBits, (value) => _ecdsaBits = value),
    'rsaBits': _draftValue(() => _rsaBits, (value) => _rsaBits = value),
    ..._protection.draftFields,
    'nameIsAutomatic': _draftViewValue(
      () => _nameIsAutomatic,
      (value) => _nameIsAutomatic = value,
    ),
  };

  late final TextEditingController _nameController;
  late final TextEditingController _passphraseController;
  String _keyType = 'ecdsa';
  int _ecdsaBits = 521;
  int _rsaBits = 4096;
  bool _passphraseVisible = false;
  final _protection = _GeneratedKeyProtection();
  bool _generating = false;
  String? _error;
  late bool _nameIsAutomatic;
  bool _settingAutomaticName = false;

  int? get _selectedKeySize {
    return switch (_keyType) {
      'ecdsa' => _ecdsaBits,
      'rsa' => _rsaBits,
      _ => null,
    };
  }

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _nameIsAutomatic = true;
    _nameController.addListener(_handleNameChanged);
    _passphraseController = TextEditingController()
      ..addListener(_handlePassphraseChanged);
    _refreshAutomaticName();
  }

  @override
  void dispose() {
    _nameController.removeListener(_handleNameChanged);
    _nameController.dispose();
    _passphraseController.dispose();
    _protection.dispose();
    super.dispose();
  }

  void _handlePassphraseChanged() {
    if (!restoringEditorDraft &&
        _protection.updatePassphrase(_passphraseController.text)) {
      setState(() {});
    }
  }

  void _handleNameChanged() {
    if (restoringEditorDraft) return;
    if (_settingAutomaticName) return;
    final name = _nameController.text;
    _nameIsAutomatic = name.trim().isEmpty || name == _suggestedName();
  }

  void _refreshAutomaticName() {
    if (restoringEditorDraft) return;
    if (!_nameIsAutomatic) return;
    final suggested = _suggestedName();
    if (_nameController.text == suggested) return;
    _settingAutomaticName = true;
    _nameController.value = TextEditingValue(
      text: suggested,
      selection: TextSelection.collapsed(offset: suggested.length),
    );
    _settingAutomaticName = false;
  }

  String _suggestedName() => '${_generatedKeyTypeLabel(_keyType)} key';

  Future<void> _generate() async {
    final name = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : _suggestedName();
    if (name.isEmpty) {
      setState(() => _error = tr('common.validation.nameRequired'));
      return;
    }

    final passphrase = _passphraseController.text;
    final rounds = _protection.roundsFor(passphrase);
    if (rounds == null) {
      setState(() => _error = tr('workspace.keys.fido2.roundsRange'));
      return;
    }

    setState(() {
      _generating = true;
      _error = null;
    });

    try {
      final savedPassphrase =
          _protection.savePassphrase && passphrase.isNotEmpty
          ? passphrase
          : null;
      final generated = await widget.generateKey(
        type: _keyType,
        comment: name,
        passphrase: passphrase,
        cipher: _protection.cipher,
        rounds: rounds,
        bits: _selectedKeySize,
      );
      if (!mounted) return;
      await widget.onSave(
        KeyEntry(
          name: name,
          privateKey: generated.privateKey,
          publicKey: generated.publicKey,
          passphrase: savedPassphrase,
        ),
      );
      if (mounted) {
        setState(() => _generating = false);
      }
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _generating = false;
        _error = '$error';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return _EditorShell(
      title: tr('workspace.label.generateKey', fallback: 'Generate Key'),
      onClose: widget.onClose,
      onSave: _generate,
      saving: _generating,
      error: _error,
      saveLabel: tr(
        'workspace.keys.generateAndSave',
        fallback: 'Generate & save',
      ),
      savingLabel: tr('workspace.keys.generating', fallback: 'Generating…'),
      children: [
        _WorkspaceFormSection(
          title: tr('common.label.key', fallback: 'Key'),
          children: [
            _WorkspaceInput(
              controller: _nameController,
              label: tr('common.label.name', fallback: 'Name'),
              autofocus: true,
            ),
            SizedBox(height: _workspaceFormFieldGap),
            _GeneratedKeyTypeFields(
              type: _keyType,
              size: _selectedKeySize,
              onTypeChanged: (value) {
                setState(() => _keyType = value);
                _refreshAutomaticName();
              },
              onSizeChanged: (value) {
                setState(() {
                  if (_keyType == 'ecdsa') {
                    _ecdsaBits = value;
                  } else {
                    _rsaBits = value;
                  }
                });
              },
            ),
          ],
        ),
        SizedBox(height: 14),
        _WorkspaceFormSection(
          title: tr('workspace.keys.section.security', fallback: 'Security'),
          children: [
            _WorkspaceInput(
              controller: _passphraseController,
              label: tr('common.label.passphrase', fallback: 'Passphrase'),
              obscureText: !_passphraseVisible,
              trailing: _WorkspaceButton(
                icon: _passphraseVisible
                    ? Icons.visibility_rounded
                    : Icons.visibility_off_rounded,
                tooltip: _passphraseVisible
                    ? tr(
                        'workspace.keys.action.hidePassphrase',
                        fallback: 'Hide passphrase',
                      )
                    : tr(
                        'workspace.keys.action.showPassphrase',
                        fallback: 'Show passphrase',
                      ),
                onPressed: () =>
                    setState(() => _passphraseVisible = !_passphraseVisible),
                variant: _WorkspaceButtonVariant.text,
                size: _WorkspaceControlSize.tiny,
                height: 28,
                minWidth: 28,
              ),
            ),
            ..._buildGeneratedKeyProtectionFields(_protection, setState),
          ],
        ),
      ],
    );
  }
}

class _GenerateKeyFieldLabel extends StatelessWidget {
  const _GenerateKeyFieldLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: TextStyle(
        color: _text,
        fontSize: NautermFontSizes.labelMedium,
        fontWeight: NautermFontWeights.medium,
        letterSpacing: 0,
      ),
    );
  }
}

class _WorkspaceSegmentedControl<T> extends StatelessWidget {
  const _WorkspaceSegmentedControl({
    super.key,
    required this.value,
    required this.values,
    required this.labels,
    required this.onChanged,
    this.secondRow = const [],
    this.fontWeight = NautermFontWeights.medium,
  }) : assert(values.length > 0);

  static const double _rowHeight = 26;

  final T value;
  final List<T> values;
  final List<T> secondRow;
  final Map<T, String> labels;
  final ValueChanged<T> onChanged;
  final FontWeight fontWeight;

  @override
  Widget build(BuildContext context) {
    final rows = [values, if (secondRow.isNotEmpty) secondRow];
    final activeRow = secondRow.contains(value) ? 1 : 0;
    final activeValues = rows[activeRow];
    final activeIndex = activeValues
        .indexOf(value)
        .clamp(0, activeValues.length - 1);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return Container(
      height: _rowHeight * rows.length,
      decoration: BoxDecoration(
        color: _sidebarHover,
        border: Border.all(color: _sidebarDivider),
        borderRadius: BorderRadius.circular(7),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cellWidth = constraints.maxWidth / activeValues.length;
          final rowHeight = constraints.maxHeight / rows.length;
          return Stack(
            fit: StackFit.expand,
            children: [
              Column(
                children: [
                  for (final row in rows)
                    Expanded(
                      child: Row(
                        children: [
                          for (var index = 0; index < row.length; index++)
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: index == row.length - 1
                                    ? null
                                    : Container(
                                        width: 1,
                                        height: 14,
                                        color: _sidebarDivider,
                                      ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
              if (rows.length > 1)
                Positioned(
                  left: 0,
                  right: 0,
                  top: rowHeight,
                  child: Container(height: 1, color: _sidebarDivider),
                ),
              AnimatedPositioned(
                left: activeIndex * cellWidth,
                top: activeRow * rowHeight,
                width: cellWidth,
                height: rowHeight,
                duration: duration,
                curve: Curves.easeOutCubic,
                child: Padding(
                  padding: const EdgeInsets.all(1),
                  child: DecoratedBox(
                    key: const ValueKey('generate-key-segment-indicator'),
                    decoration: BoxDecoration(
                      color: _blue,
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                ),
              ),
              Column(
                children: [
                  for (final row in rows)
                    Expanded(
                      child: Row(
                        children: [
                          for (final item in row)
                            Expanded(
                              // Keep hover and ink inside the divider lines,
                              // with the same inset as the animated indicator.
                              child: Padding(
                                padding: const EdgeInsets.all(1),
                                child: _WorkspaceSegment<T>(
                                  key: ValueKey(item),
                                  value: item,
                                  label: labels[item] ?? '$item',
                                  selected: item == value,
                                  onChanged: onChanged,
                                  fontWeight: fontWeight,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _WorkspaceSegment<T> extends StatefulWidget {
  const _WorkspaceSegment({
    super.key,
    required this.value,
    required this.label,
    required this.selected,
    required this.onChanged,
    required this.fontWeight,
  });

  final T value;
  final String label;
  final bool selected;
  final ValueChanged<T> onChanged;
  final FontWeight fontWeight;

  @override
  State<_WorkspaceSegment<T>> createState() => _WorkspaceSegmentState<T>();
}

class _WorkspaceSegmentState<T> extends State<_WorkspaceSegment<T>> {
  bool _hovered = false;
  bool _pressed = false;

  Color get _background {
    if (widget.selected) {
      if (_pressed) {
        return Colors.black.withValues(alpha: 0.08);
      }
      if (_hovered) {
        return Colors.white.withValues(alpha: 0.06);
      }
      return Colors.transparent;
    }
    if (_pressed) {
      return _workspaceMenuPressed;
    }
    if (_hovered) {
      return _workspaceMenuHover;
    }
    return Colors.transparent;
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: Material(
          color: _background,
          borderRadius: BorderRadius.circular(6),
          clipBehavior: Clip.antiAlias,
          animationDuration: const Duration(milliseconds: 90),
          child: InkWell(
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            splashColor: widget.selected
                ? Colors.white.withValues(alpha: 0.14)
                : _blue.withValues(alpha: 0.14),
            onHighlightChanged: (pressed) {
              if (_pressed != pressed) {
                setState(() => _pressed = pressed);
              }
            },
            onTap: () => widget.onChanged(widget.value),
            child: Center(
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 120),
                curve: Curves.easeOutCubic,
                style: TextStyle(
                  color: widget.selected ? Colors.white : _mutedText,
                  fontSize: NautermFontSizes.labelMedium,
                  fontWeight: widget.fontWeight,
                  letterSpacing: 0,
                ),
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _CredentialCreationMethod { paste, import, generate }

extension on _CredentialCreationMethod {
  String get label => switch (this) {
    _CredentialCreationMethod.paste => tr(
      'common.label.paste',
      fallback: 'Paste',
    ),
    _CredentialCreationMethod.import => tr(
      'common.action.import',
      fallback: 'Import',
    ),
    _CredentialCreationMethod.generate => tr(
      'workspace.keys.generate',
      fallback: 'Generate',
    ),
  };
}

class _KeyEditorContent extends StatefulWidget {
  const _KeyEditorContent({
    required this.request,
    required this.onClose,
    required this.onSave,
    this.generateKey = _generateSshKeyPair,
    required this.onDuplicate,
    required this.onExportToHost,
    required this.onExportToFile,
    required this.onDelete,
  });

  final _KeyEditorRequest request;
  final VoidCallback onClose;
  final _SaveKey onSave;
  final ValueChanged<KeyEntry> onDuplicate;
  final ValueChanged<KeyEntry> onExportToHost;
  final ValueChanged<KeyEntry> onExportToFile;
  final ValueChanged<KeyEntry> onDelete;

  final _SshKeyGenerator generateKey;

  @override
  State<_KeyEditorContent> createState() => _KeyEditorContentState();
}

class _KeyEditorContentState extends State<_KeyEditorContent>
    with _WorkspaceEditorDraftState<_KeyEditorContent> {
  @override
  Map<String, _WorkspaceDraftField> get draftFields => {
    'name': _WorkspaceDraftField.text(_nameController),
    'private': _WorkspaceDraftField.text(_privateController),
    'public': _WorkspaceDraftField.text(_publicController),
    'certificate': _WorkspaceDraftField.text(_certificateController),
    'passphrase': _WorkspaceDraftField.text(_passphraseController),
    ..._protection.draftFields,
    'creationMethod': _draftViewValue(
      () => _creationMethod,
      (value) => _creationMethod = value,
    ),
    'generatedKeyType': _draftValue(
      () => _generatedKeyType,
      (value) => _generatedKeyType = value,
    ),
    'ecdsaBits': _draftValue(() => _ecdsaBits, (value) => _ecdsaBits = value),
    'rsaBits': _draftValue(() => _rsaBits, (value) => _rsaBits = value),
    'nameIsAutomatic': _draftViewValue(
      () => _nameIsAutomatic,
      (value) => _nameIsAutomatic = value,
    ),
  };

  final GlobalKey _importDropKey = GlobalKey();
  late final TextEditingController _nameController;
  late final TextEditingController _privateController;
  late final TextEditingController _publicController;
  late final TextEditingController _certificateController;
  late final TextEditingController _passphraseController;
  StreamSubscription<NautermFileDropEvent>? _fileDropSubscription;
  bool _saving = false;
  bool _generating = false;
  bool _importing = false;
  bool _pickerLaunchPending = false;
  bool _dropHovered = false;
  bool _passphraseVisible = false;
  final _protection = _GeneratedKeyProtection();
  _CredentialCreationMethod _creationMethod = _CredentialCreationMethod.paste;
  String _generatedKeyType = 'ecdsa';
  int _ecdsaBits = 521;
  int _rsaBits = 4096;
  String? _error;
  String? _privateKeyError;
  String? _certificateError;
  late bool _nameIsAutomatic;
  bool _settingAutomaticName = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.request.initial;
    _nameController = TextEditingController(
      text: initial?.name ?? widget.request.initialName ?? '',
    );
    _privateController = TextEditingController(text: initial?.privateKey ?? '');
    _publicController = TextEditingController(text: initial?.publicKey ?? '');
    _certificateController = TextEditingController(
      text: initial?.certificate ?? '',
    );
    _passphraseController = TextEditingController(
      text: initial?.passphrase ?? '',
    )..addListener(_handlePassphraseChanged);
    _nameIsAutomatic = _nameController.text.trim().isEmpty;
    _nameController.addListener(_handleNameChanged);
    _privateController.addListener(_handlePrivateKeyChanged);
    _publicController.addListener(_refreshAutomaticName);
    _certificateController.addListener(_refreshAutomaticName);
    _certificateController.addListener(_handleCertificateChanged);
    _refreshAutomaticName();
    if (initial == null) {
      NautermFileDropChannel.instance.ensureInitialized();
      _fileDropSubscription = NautermFileDropChannel.instance.events.listen(
        _handleFileDropEvent,
      );
      unawaited(NautermFileDropChannel.instance.setEnabled(true));
    }
  }

  @override
  void dispose() {
    unawaited(_fileDropSubscription?.cancel());
    if (widget.request.initial == null) {
      unawaited(NautermFileDropChannel.instance.setEnabled(false));
    }
    _nameController.removeListener(_handleNameChanged);
    _privateController.removeListener(_handlePrivateKeyChanged);
    _publicController.removeListener(_refreshAutomaticName);
    _certificateController.removeListener(_refreshAutomaticName);
    _certificateController.removeListener(_handleCertificateChanged);
    _nameController.dispose();
    _privateController.dispose();
    _publicController.dispose();
    _certificateController.dispose();
    _passphraseController.dispose();
    _protection.dispose();
    super.dispose();
  }

  void _handlePassphraseChanged() {
    if (!restoringEditorDraft &&
        _protection.updatePassphrase(_passphraseController.text)) {
      setState(() {});
    }
  }

  void _handleNameChanged() {
    if (restoringEditorDraft) return;
    if (_settingAutomaticName) return;
    final name = _nameController.text;
    _nameIsAutomatic = name.trim().isEmpty || name == _suggestedName();
  }

  bool get _keyRequiresPassphrase =>
      sshPrivateKeyRequiresPassphrase(_privateController.text);

  void _handlePrivateKeyChanged() {
    _refreshAutomaticName();
    setState(() {
      if (_privateController.text.trim().isNotEmpty) _privateKeyError = null;
    });
  }

  void _handleCertificateChanged() {
    if (_certificateError != null &&
        _certificateController.text.trim().isNotEmpty) {
      setState(() => _certificateError = null);
    }
  }

  bool get _usesCredentialCreationFlow =>
      widget.request.initial == null && widget.request.credentialCreation;

  bool get _isGenerating =>
      _usesCredentialCreationFlow &&
      _creationMethod == _CredentialCreationMethod.generate;

  bool get _canImportFiles =>
      widget.request.initial == null &&
      (!_usesCredentialCreationFlow ||
          _creationMethod == _CredentialCreationMethod.import);

  int? get _selectedGeneratedKeySize {
    return switch (_generatedKeyType) {
      'ecdsa' => _ecdsaBits,
      'rsa' => _rsaBits,
      _ => null,
    };
  }

  void _refreshAutomaticName() {
    if (restoringEditorDraft) return;
    if (!_nameIsAutomatic) return;
    final suggested = _suggestedName();
    if (_nameController.text == suggested) return;
    _settingAutomaticName = true;
    _nameController.value = TextEditingValue(
      text: suggested,
      selection: TextSelection.collapsed(offset: suggested.length),
    );
    _settingAutomaticName = false;
  }

  String _suggestedName() {
    if (_isGenerating) {
      return '${_generatedKeyTypeLabel(_generatedKeyType)} key';
    }
    return _sshCredentialDisplayType(
      privateKey: _privateController.text,
      publicKey: _publicController.text,
      certificate: _certificateController.text,
    );
  }

  bool _dropEventInsideTarget(NautermFileDropEvent event) {
    final x = event.x;
    final y = event.y;
    if (x == null || y == null) {
      return true;
    }
    final renderObject = _importDropKey.currentContext?.findRenderObject();
    if (renderObject is! RenderBox || !renderObject.hasSize) {
      return false;
    }
    final bounds = renderObject.localToGlobal(Offset.zero) & renderObject.size;
    return bounds.contains(Offset(x, y));
  }

  void _handleFileDropEvent(NautermFileDropEvent event) {
    if (!mounted || !_canImportFiles) {
      return;
    }
    switch (event.type) {
      case NautermFileDropEventType.dragging:
        final hovered = _dropEventInsideTarget(event);
        if (_dropHovered != hovered) {
          setState(() => _dropHovered = hovered);
        }
      case NautermFileDropEventType.exited:
        if (_dropHovered) {
          setState(() => _dropHovered = false);
        }
      case NautermFileDropEventType.dropped:
        final inside = _dropEventInsideTarget(event);
        if (_dropHovered) {
          setState(() => _dropHovered = false);
        }
        if (inside && event.paths.isNotEmpty) {
          unawaited(_importCredentialFile(io.File(event.paths.first)));
        }
    }
  }

  Future<void> _pickCredentialFile() async {
    if (_importing || _pickerLaunchPending) {
      return;
    }
    _pickerLaunchPending = true;
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 240));
    if (!mounted) {
      _pickerLaunchPending = false;
      return;
    }
    final XFile? file;
    try {
      file = await openFile(initialDirectory: _defaultSshKeyDirectoryPath());
    } on Object {
      if (mounted) {
        setState(() {
          _error = tr(
            'workspace.keys.import.pickerFailed',
            fallback: 'Could not open the key import picker.',
          );
        });
      }
      return;
    } finally {
      _pickerLaunchPending = false;
    }
    if (!mounted) {
      return;
    }
    if (file == null || file.path.trim().isEmpty) {
      return;
    }
    await _importCredentialFile(io.File(file.path));
  }

  Future<void> _importCredentialFile(io.File file) async {
    if (_importing || _pickerLaunchPending) {
      return;
    }
    setState(() {
      _importing = true;
      _error = null;
    });
    try {
      final imported = await _readSshKeyFile(file);
      if (!mounted) {
        return;
      }
      setState(() {
        _privateController.text = imported.privateKey;
        _publicController.text = imported.publicKey ?? '';
        _certificateController.text = imported.certificate ?? '';
        _importing = false;
      });
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _importing = false;
        _error = tr(
          'workspace.keys.import.failure',
          fallback: 'Unable to import key: {error}',
          args: {'error': error is FormatException ? error.message : error},
        );
      });
    }
  }

  Future<void> _save() async {
    if (_isGenerating) {
      await _generate();
      return;
    }
    final name = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : _suggestedName();
    if (name.isEmpty) {
      setState(() => _error = tr('common.validation.nameRequired'));
      return;
    }
    if (_privateController.text.trim().isEmpty) {
      setState(() {
        _privateKeyError = tr(
          'workspace.keys.validation.privateKeyRequired',
          fallback: 'Private key is required.',
        );
        _error = null;
      });
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(
        KeyEntry(
          id: widget.request.initial?.id,
          name: name,
          privateKey: _emptyToNull(_privateController.text),
          publicKey: _emptyToNull(_publicController.text),
          certificate: _emptyToNull(_certificateController.text),
          passphrase:
              _keyRequiresPassphrase && _passphraseController.text.isNotEmpty
              ? _passphraseController.text
              : null,
        ),
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '$error';
      });
    }
  }

  Future<void> _generate() async {
    final name = _nameController.text.trim().isNotEmpty
        ? _nameController.text.trim()
        : _suggestedName();
    if (name.isEmpty) {
      setState(() => _error = tr('common.validation.nameRequired'));
      return;
    }

    final passphrase = _passphraseController.text;
    final rounds = _protection.roundsFor(passphrase);
    if (rounds == null) {
      setState(() => _error = tr('workspace.keys.fido2.roundsRange'));
      return;
    }

    setState(() {
      _generating = true;
      _error = null;
    });
    try {
      final savedPassphrase =
          _protection.savePassphrase && passphrase.isNotEmpty
          ? passphrase
          : null;
      final generated = await widget.generateKey(
        type: _generatedKeyType,
        comment: name,
        passphrase: passphrase,
        cipher: _protection.cipher,
        rounds: rounds,
        bits: _selectedGeneratedKeySize,
      );
      if (!mounted) return;
      await widget.onSave(
        KeyEntry(
          name: name,
          privateKey: generated.privateKey,
          publicKey: generated.publicKey,
          passphrase: savedPassphrase,
          certificate: _emptyToNull(_certificateController.text),
        ),
      );
      if (mounted) {
        setState(() => _generating = false);
      }
    } on Object catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _generating = false;
        _error = '$error';
      });
    }
  }

  void _selectCreationMethod(_CredentialCreationMethod method) {
    if (method == _creationMethod) {
      return;
    }
    setState(() {
      _creationMethod = method;
      _dropHovered = false;
      _error = null;
    });
    _refreshAutomaticName();
  }

  Widget _buildCredentialNameInput() {
    final input = _WorkspaceInput(
      controller: _nameController,
      label: tr('common.label.name', fallback: 'Name'),
      autofocus: true,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 96) {
          return input;
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: const Color(0xff075e92),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.key_rounded, color: Colors.white, size: 20),
            ),
            SizedBox(width: 10),
            Expanded(child: input),
          ],
        );
      },
    );
  }

  Widget _buildPassphraseInput() => KeyedSubtree(
    key: const ValueKey('key-passphrase-input'),
    child: _WorkspaceInput(
      controller: _passphraseController,
      label: tr('common.label.passphrase', fallback: 'Passphrase'),
      obscureText: !_passphraseVisible,
      trailing: _WorkspaceButton(
        icon: _passphraseVisible
            ? Icons.visibility_rounded
            : Icons.visibility_off_rounded,
        tooltip: _passphraseVisible
            ? tr(
                'workspace.keys.action.hidePassphrase',
                fallback: 'Hide passphrase',
              )
            : tr(
                'workspace.keys.action.showPassphrase',
                fallback: 'Show passphrase',
              ),
        onPressed: () =>
            setState(() => _passphraseVisible = !_passphraseVisible),
        variant: _WorkspaceButtonVariant.text,
        size: _WorkspaceControlSize.tiny,
        height: 28,
        minWidth: 28,
      ),
    ),
  );

  Widget _buildDetectedPassphraseInput() {
    final visible = _keyRequiresPassphrase;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);

    return AnimatedSize(
      key: const ValueKey('key-passphrase-animation'),
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      clipBehavior: Clip.hardEdge,
      child: visible
          ? Padding(
              padding: EdgeInsets.only(top: _workspaceFormFieldGap),
              child: _buildPassphraseInput(),
            )
          : const SizedBox.shrink(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final initial = widget.request.initial;
    final credentialCreation = _usesCredentialCreationFlow;
    // Key and Certificate differ only while choosing a related creation
    // flow. Once a record exists, it is always a Key and exposes the
    // optional certificate material alongside its private/public key.
    final showCertificateField =
        initial != null || widget.request.certificateMode;
    final methods = [
      _CredentialCreationMethod.paste,
      _CredentialCreationMethod.import,
      _CredentialCreationMethod.generate,
    ];

    return _EditorShell(
      title: initial == null
          ? tr('workspace.label.newKey', fallback: 'New Key')
          : tr('workspace.label.editKey', fallback: 'Edit Key'),
      onClose: widget.onClose,
      onSave: _save,
      saving: _saving || _generating,
      error: _error,
      saveLabel: _isGenerating
          ? tr('workspace.keys.generateAndSave', fallback: 'Generate & save')
          : tr('common.action.save', fallback: 'Save'),
      savingLabel: _isGenerating
          ? tr('workspace.keys.generating', fallback: 'Generating…')
          : tr('common.label.saving', fallback: 'Saving…'),
      headerActions: initial?.id == null || _saving || _generating
          ? const []
          : [
              _EditorShellMenuAction.exportToHost(
                () => widget.onExportToHost(initial!),
              ),
              _EditorShellMenuAction.exportToFile(
                () => widget.onExportToFile(initial!),
              ),
              _EditorShellMenuAction.duplicate(
                () => widget.onDuplicate(initial!),
              ),
              _EditorShellMenuAction.delete(() => widget.onDelete(initial!)),
            ],
      children: [
        if (credentialCreation) ...[
          _WorkspaceSegmentedControl<_CredentialCreationMethod>(
            value: _creationMethod,
            values: methods,
            labels: {for (final method in methods) method: method.label},
            onChanged: _selectCreationMethod,
          ),
          SizedBox(height: 14),
        ],
        if (!credentialCreation ||
            _creationMethod == _CredentialCreationMethod.paste)
          _WorkspaceFormSection(
            title: tr('common.label.key', fallback: 'Key'),
            children: [
              _buildCredentialNameInput(),
              _buildDetectedPassphraseInput(),
              SizedBox(height: _workspaceFormFieldGap),
              _WorkspaceInput(
                controller: _privateController,
                label: tr('common.label.privateKey', fallback: 'Private key'),
                isRequired: true,
                errorText: _privateKeyError,
                minLines: 4,
                maxLines: 8,
                growable: true,
              ),
              if (!credentialCreation || !widget.request.certificateMode) ...[
                SizedBox(height: _workspaceFormFieldGap),
                _WorkspaceInput(
                  controller: _publicController,
                  label: tr('common.label.publicKey', fallback: 'Public key'),
                  minLines: 4,
                  maxLines: 8,
                  growable: true,
                ),
              ],
              if (showCertificateField) ...[
                SizedBox(height: _workspaceFormFieldGap),
                _WorkspaceInput(
                  controller: _certificateController,
                  label: tr(
                    'workspace.label.certificate',
                    fallback: 'Certificate',
                  ),
                  errorText: _certificateError,
                  minLines: 4,
                  maxLines: 8,
                  growable: true,
                ),
              ],
            ],
          ),
        if (credentialCreation &&
            _creationMethod == _CredentialCreationMethod.import) ...[
          _WorkspaceFormSection(
            title: tr('common.label.key', fallback: 'Key'),
            children: [
              _buildCredentialNameInput(),
              _buildDetectedPassphraseInput(),
              SizedBox(height: _workspaceFormFieldGap),
              if (widget.request.certificateMode) ...[
                _WorkspaceInput(
                  controller: _certificateController,
                  label: tr(
                    'workspace.label.certificate',
                    fallback: 'Certificate',
                  ),
                  errorText: _certificateError,
                  minLines: 4,
                  maxLines: 8,
                  growable: true,
                ),
                SizedBox(height: _workspaceFormFieldGap),
              ],
              if (_privateController.text.trim().isEmpty)
                _KeyFileImportPanel(
                  dropKey: _importDropKey,
                  hovered: _dropHovered,
                  importing: _importing,
                  errorText: _privateKeyError,
                  onPressed: _pickCredentialFile,
                )
              else
                _WorkspaceInput(
                  controller: _privateController,
                  label: tr('common.label.privateKey', fallback: 'Private key'),
                  isRequired: true,
                  errorText: _privateKeyError,
                  minLines: 4,
                  maxLines: 8,
                  growable: true,
                ),
              if (widget.request.certificateMode &&
                  _privateController.text.trim().isNotEmpty) ...[
                SizedBox(height: _workspaceFormFieldGap),
                _WorkspaceInput(
                  controller: _publicController,
                  label: tr('common.label.publicKey', fallback: 'Public key'),
                  minLines: 4,
                  maxLines: 8,
                  growable: true,
                ),
              ],
            ],
          ),
        ],
        if (credentialCreation &&
            _creationMethod == _CredentialCreationMethod.generate) ...[
          _WorkspaceFormSection(
            title: tr('common.label.key', fallback: 'Key'),
            children: [
              _buildCredentialNameInput(),
              SizedBox(height: _workspaceFormFieldGap),
              _GeneratedKeyTypeFields(
                type: _generatedKeyType,
                size: _selectedGeneratedKeySize,
                onTypeChanged: (value) {
                  setState(() => _generatedKeyType = value);
                  _refreshAutomaticName();
                },
                onSizeChanged: (value) {
                  setState(() {
                    if (_generatedKeyType == 'ecdsa') {
                      _ecdsaBits = value;
                    } else {
                      _rsaBits = value;
                    }
                  });
                },
              ),
            ],
          ),
        ],
        if (_isGenerating) ...[
          SizedBox(height: 14),
          _WorkspaceFormSection(
            title: tr('workspace.keys.section.security', fallback: 'Security'),
            children: [
              _buildPassphraseInput(),
              ..._buildGeneratedKeyProtectionFields(_protection, setState),
            ],
          ),
        ],
        if (initial == null && !credentialCreation) ...[
          SizedBox(height: 14),
          _WorkspaceFormSection(
            title: tr('common.action.import', fallback: 'Import'),
            children: [
              _KeyFileImportPanel(
                dropKey: _importDropKey,
                hovered: _dropHovered,
                importing: _importing,
                errorText: null,
                onPressed: _pickCredentialFile,
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _KeyFileImportPanel extends StatelessWidget {
  const _KeyFileImportPanel({
    required this.dropKey,
    required this.hovered,
    required this.importing,
    required this.errorText,
    required this.onPressed,
  });

  final GlobalKey dropKey;
  final bool hovered;
  final bool importing;
  final String? errorText;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final outline = hovered ? _blue : _sidebarDivider;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(9),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CustomPaint(
          key: dropKey,
          foregroundPainter: _DashedShapeBorderPainter(
            shape: shape,
            color: outline,
          ),
          child: Material(
            color: hovered
                ? _blue.withValues(alpha: _workspaceDark ? 0.14 : 0.07)
                : _surface.withValues(alpha: 0.48),
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: importing ? null : onPressed,
              hoverColor: _sidebarHover,
              splashColor: _blue.withValues(alpha: 0.12),
              child: SizedBox(
                height: 112,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final icon = SizedBox(
                      width: math.min(28, constraints.maxWidth),
                      height: 28,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Icon(
                          Icons.upload_file_rounded,
                          size: 28,
                          color: hovered ? _blue : _mutedText,
                        ),
                      ),
                    );
                    return Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        icon,
                        SizedBox(height: 9),
                        Text(
                          hovered
                              ? tr(
                                  'workspace.keys.import.drop',
                                  fallback: 'Drop the private key to import',
                                )
                              : tr(
                                  'workspace.keys.import.drag',
                                  fallback: 'Drag and drop a private key file',
                                ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: hovered ? _blue : _text,
                            fontSize: NautermFontSizes.labelLarge,
                            fontWeight: NautermFontWeights.medium,
                            letterSpacing: 0,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: _workspaceFormFieldGap),
        _WorkspaceButton(
          label: importing
              ? tr('workspace.keys.import.importing', fallback: 'Importing…')
              : tr(
                  'workspace.keys.import.fromFile',
                  fallback: 'Import from key file',
                ),
          icon: Icons.file_open_rounded,
          onPressed: importing ? null : onPressed,
          variant: _WorkspaceButtonVariant.solid,
          type: _WorkspaceButtonType.primary,
          size: _WorkspaceControlSize.large,
          fullWidth: true,
        ),
        if (errorText != null) ...[
          const SizedBox(height: 6),
          Text(
            errorText!,
            style: const TextStyle(
              color: Color(0xffe5453d),
              fontSize: NautermFontSizes.labelSmall,
              fontWeight: NautermFontWeights.medium,
              letterSpacing: 0,
            ),
          ),
        ],
      ],
    );
  }
}

class _ImportedSshKeyFile {
  const _ImportedSshKeyFile({
    required this.privateKey,
    this.publicKey,
    this.certificate,
  });

  final String privateKey;
  final String? publicKey;
  final String? certificate;
}

Future<_ImportedSshKeyFile> _readSshKeyFile(io.File file) async {
  const maximumKeyFileBytes = 4 * 1024 * 1024;
  final selectedText = await _readSshCredentialFile(
    file,
    maximumBytes: maximumKeyFileBytes,
  );
  final selectedValue = selectedText.trim();
  final selectedCertificate =
      _sshCertificateBaseWireType(selectedValue) != null;
  final io.File privateFile;
  final String? certificate;
  if (selectedCertificate) {
    if (!file.path.endsWith('-cert.pub')) {
      throw FormatException(
        tr(
          'workspace.keys.import.certificateFilenameRequired',
          fallback: 'The certificate filename must end with -cert.pub so its private key can be found.',
        ),
      );
    }
    privateFile = io.File(
      file.path.substring(0, file.path.length - '-cert.pub'.length),
    );
    if (!await privateFile.exists()) {
      throw FormatException(
        tr(
          'workspace.keys.import.missingPrivateKey',
          fallback:
              'The matching private key was not found next to the certificate.',
        ),
      );
    }
    certificate = selectedValue;
  } else {
    privateFile = file;
    final certificateFile = io.File('${file.path}-cert.pub');
    if (await certificateFile.exists()) {
      final candidate = (await _readSshCredentialFile(
        certificateFile,
        maximumBytes: maximumKeyFileBytes,
      )).trim();
      certificate = _sshCertificateBaseWireType(candidate) == null
          ? null
          : candidate;
    } else {
      certificate = null;
    }
  }

  final privateKey = selectedCertificate
      ? await _readSshCredentialFile(
          privateFile,
          maximumBytes: maximumKeyFileBytes,
        )
      : selectedText;
  final normalized = privateKey.trim();
  if (_looksLikeSshPublicKey(normalized)) {
    throw FormatException(
      tr(
        'workspace.keys.import.privateKeyExpected',
        fallback: 'Select a private key file, not a public key.',
      ),
    );
  }
  if (!_looksLikeSshPrivateKey(normalized)) {
    throw FormatException(
      tr(
        'workspace.keys.import.invalidPrivateKey',
        fallback: 'The selected file is not a private key.',
      ),
    );
  }

  String? publicKey;
  final publicFile = io.File('${privateFile.path}.pub');
  if (await publicFile.exists()) {
    final candidate = (await _readSshCredentialFile(
      publicFile,
      maximumBytes: maximumKeyFileBytes,
    )).trim();
    if (candidate.isNotEmpty &&
        _sshCertificateBaseWireType(candidate) == null) {
      publicKey = candidate;
    }
  }

  return _ImportedSshKeyFile(
    privateKey: privateKey,
    publicKey: publicKey,
    certificate: certificate,
  );
}

Future<String> _readSshCredentialFile(
  io.File file, {
  required int maximumBytes,
}) async {
  final size = await file.length();
  if (size <= 0) {
    throw FormatException(
      tr(
        'workspace.keys.import.emptyFile',
        fallback: 'The selected file is empty.',
      ),
    );
  }
  if (size > maximumBytes) {
    throw FormatException(
      tr(
        'workspace.keys.import.fileTooLarge',
        fallback: 'The selected file is too large.',
      ),
    );
  }
  final value = await file.readAsString();
  if (value.trim().isEmpty) {
    throw FormatException(
      tr(
        'workspace.keys.import.emptyFile',
        fallback: 'The selected file is empty.',
      ),
    );
  }
  return value;
}

bool _looksLikeSshPublicKey(String value) {
  final firstLine = value.split(RegExp(r'\r?\n')).first.trim();
  return firstLine.startsWith('ssh-') ||
      firstLine.startsWith('ecdsa-') ||
      firstLine.startsWith('sk-ssh-') ||
      firstLine.startsWith('sk-ecdsa-');
}

bool _looksLikeSshPrivateKey(String value) {
  final firstLine = value.split(RegExp(r'\r?\n')).first.trim();
  return (firstLine.startsWith('-----BEGIN ') &&
          firstLine.endsWith(' PRIVATE KEY-----')) ||
      firstLine.startsWith('PuTTY-User-Key-File-');
}

class _GeneratedKeyTypeFields extends StatelessWidget {
  const _GeneratedKeyTypeFields({
    required this.type,
    required this.size,
    required this.onTypeChanged,
    required this.onSizeChanged,
  });

  final String type;
  final int? size;
  final ValueChanged<String> onTypeChanged;
  final ValueChanged<int> onSizeChanged;

  @override
  Widget build(BuildContext context) {
    final selectedSize = size;
    final (sizeLabel, sizes) = switch (type) {
      'ecdsa' => ('workspace.keys.field.curveSize', const [521, 384, 256]),
      'rsa' => ('workspace.keys.field.size', const [4096, 2048, 1024]),
      _ => (null, const <int>[]),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _GenerateKeyFieldLabel(tr('workspace.keys.field.type')),
        const SizedBox(height: 8),
        _WorkspaceSegmentedControl<String>(
          key: const ValueKey('generate-key-type-segments'),
          value: type,
          values: const ['ed25519', 'ecdsa', 'rsa'],
          secondRow: const ['mldsa44-ed25519', 'mldsa87-p384'],
          labels: const {
            'ed25519': 'ED25519',
            'ecdsa': 'ECDSA',
            'rsa': 'RSA',
            'mldsa44-ed25519': 'MLDSA44-ED25519',
            'mldsa87-p384': 'MLDSA87-P384',
          },
          onChanged: onTypeChanged,
        ),
        AnimatedSize(
          alignment: Alignment.topCenter,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: sizeLabel == null || selectedSize == null
              ? const SizedBox.shrink()
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: _workspaceFormFieldGap),
                    _GenerateKeyFieldLabel(tr(sizeLabel)),
                    const SizedBox(height: 8),
                    _WorkspaceSegmentedControl<int>(
                      value: selectedSize,
                      values: sizes,
                      labels: {for (final size in sizes) size: '$size'},
                      onChanged: onSizeChanged,
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

String _generatedKeyTypeLabel(String type) {
  return switch (type) {
    'ed25519' => 'ED25519',
    'ecdsa' => 'ECDSA',
    'rsa' => 'RSA',
    'mldsa44-ed25519' => 'MLDSA44-ED25519',
    'mldsa87-p384' => 'MLDSA87-P384',
    _ => 'SSH',
  };
}

String _sshCredentialDisplayType({
  required String privateKey,
  required String publicKey,
  required String certificate,
}) {
  final material = '$certificate\n$publicKey\n$privateKey'.toLowerCase();
  final certificateType = _sshCertificateBaseWireType(certificate);
  if (certificateType != null) {
    return '${_keyTypeLabelFromWireName(certificateType)} SSH Certificate';
  }
  final type = switch (true) {
    _ when material.contains('sk-ssh-ed25519') => 'FIDO2 ED25519',
    _ when material.contains('sk-ecdsa') => 'FIDO2 ECDSA',
    _ when material.contains('ssh-mldsa44-ed25519') => 'MLDSA44-ED25519',
    _ when material.contains('ssh-mldsa87-p384') => 'MLDSA87-P384',
    _ when material.contains('ed25519') => 'ED25519',
    _ when material.contains('ecdsa') || material.contains('begin ec ') =>
      'ECDSA',
    _ when material.contains('ssh-rsa') || material.contains('begin rsa ') =>
      'RSA',
    _ when material.contains('dsa') => 'DSA',
    _ => 'SSH',
  };
  return '$type key';
}

String? _defaultSshKeyDirectoryPath() {
  final home = io.Platform.isWindows
      ? io.Platform.environment['USERPROFILE']
      : io.Platform.environment['HOME'];
  if (home == null || home.trim().isEmpty) {
    return null;
  }
  final sshDirectory = '$home${io.Platform.pathSeparator}.ssh';
  return io.Directory(sshDirectory).existsSync() ? sshDirectory : home;
}

typedef _SshKeyGenerator = Future<_GeneratedSshKeyPair> Function({
  required String type,
  required String comment,
  required String passphrase,
  required String cipher,
  required int rounds,
  int? bits,
});

class _GeneratedSshKeyPair {
  const _GeneratedSshKeyPair({
    required this.privateKey,
    required this.publicKey,
  });

  final String privateKey;
  final String publicKey;
}

Future<_GeneratedSshKeyPair> _generateSshKeyPair({
  required String type,
  required String comment,
  required String passphrase,
  required String cipher,
  required int rounds,
  int? bits,
}) async {
  final key = await generateNativeSshKey(
    kind: type,
    name: comment,
    passphrase: passphrase,
    cipher: cipher,
    rounds: rounds,
    bits: bits,
  );
  return _GeneratedSshKeyPair(
    privateKey: key.privateKey.trimRight(),
    publicKey: key.publicKey,
  );
}

const _defaultKeyRounds = 100;
const _keyRoundPresets = [16, 64, _defaultKeyRounds, 1000];

int? _parseKeyRounds(String text, String passphrase) {
  if (passphrase.isEmpty) return _defaultKeyRounds;
  final value = int.tryParse(text);
  return value != null && value >= 16 && value <= 2000 ? value : null;
}

class _KeyRoundsField extends StatelessWidget {
  const _KeyRoundsField({required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: controller,
    builder: (context, value, _) => _WorkspaceSelect<int>(
      label: context.tr('workspace.keys.field.rounds'),
      value: int.tryParse(value.text) ?? 0,
      editable: true,
      digitsOnly: true,
      inputController: controller,
      items: [
        for (final rounds in _keyRoundPresets)
          DropdownMenuItem(value: rounds, child: Text('$rounds')),
      ],
      onChanged: (rounds) {
        if (rounds != null) controller.text = '$rounds';
      },
    ),
  );
}

class _GeneratedKeyProtection {
  final rounds = TextEditingController(text: '$_defaultKeyRounds');
  String cipher = 'aes256-ctr';
  bool savePassphrase = false;
  bool hasPassphrase = false;

  Map<String, _WorkspaceDraftField> get draftFields => {
    'rounds': _WorkspaceDraftField.text(rounds),
    'cipher': _draftValue(() => cipher, (value) => cipher = value),
    'savePassphrase': _draftValue(
      () => savePassphrase,
      (value) => savePassphrase = value,
    ),
    'hasPassphrase': _draftViewValue(
      () => hasPassphrase,
      (value) => hasPassphrase = value,
    ),
  };

  bool updatePassphrase(String value) {
    if (value.isNotEmpty == hasPassphrase) return false;
    hasPassphrase = value.isNotEmpty;
    savePassphrase = hasPassphrase;
    return true;
  }

  int? roundsFor(String passphrase) => _parseKeyRounds(rounds.text, passphrase);

  void dispose() => rounds.dispose();
}

List<Widget> _buildGeneratedKeyProtectionFields(
  _GeneratedKeyProtection protection,
  void Function(VoidCallback) setState,
) => [
  if (protection.hasPassphrase) ...[
    const SizedBox(height: _workspaceFormFieldGap),
    _GenerateKeyFieldLabel(tr('workspace.keys.fido2.cipher.label')),
    const SizedBox(height: 8),
    _WorkspaceSegmentedControl<String>(
      value: protection.cipher,
      values: const ['aes256-ctr', 'aes128-ctr', '3des-cbc', 'des-cbc'],
      labels: const {
        'aes256-ctr': 'AES-256',
        'aes128-ctr': 'AES-128',
        '3des-cbc': '3DES',
        'des-cbc': 'DES',
      },
      onChanged: (value) => setState(() => protection.cipher = value),
    ),
    const SizedBox(height: _workspaceFormFieldGap),
    _KeyRoundsField(controller: protection.rounds),
  ],
  const SizedBox(height: _workspaceFormFieldGap),
  _WorkspaceToggleRow(
    label: tr(
      'workspace.keys.label.savePassphrase',
      fallback: 'Save passphrase',
    ),
    value: protection.hasPassphrase && protection.savePassphrase,
    onChanged: protection.hasPassphrase
        ? (value) => setState(() => protection.savePassphrase = value)
        : null,
  ),
];
