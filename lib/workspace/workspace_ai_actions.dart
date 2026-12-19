part of 'nauterm_workspace.dart';

extension _WorkspaceAiActions on _NautermWorkspaceState {
  Map<String, AiActionHandler> _workspaceAiActions(
    AiConversationController conversation,
  ) {
    final workspace = _selectedWorkspace;
    final workspacePage = _workspaceAssistantScope;
    final origin = workspacePage
        ? null
        : _aiTerminalController(_selectedTerminalTab);
    void checkWorkspace(bool Function() cancelled, {bool opened = false}) {
      if (cancelled() ||
          !mounted ||
          !identical(workspace, _selectedWorkspace) ||
          !identical(workspace.aiConversation, conversation) ||
          (!opened && workspacePage != _workspaceAssistantScope) ||
          (!workspacePage &&
              !opened &&
              (origin == null ||
                  !identical(
                    origin,
                    _aiTerminalController(_selectedTerminalTab),
                  ))) ||
          _loadingData ||
          _dataStore == null) {
        throw StateError('Workspace unavailable.');
      }
    }

    AiActionHandler bind(
      FutureOr<Object?> Function(Map<String, String>) action,
    ) {
      return (args, cancelled) async {
        checkWorkspace(cancelled);
        return action(args);
      };
    }

    if (_loadingData || _dataStore == null) return const {};
    return {
      if (workspacePage)
        if (_aiSftpKey case final key?)
          for (final name in const [
            'list_sftp_files',
            'read_sftp_text',
            'write_sftp_text',
            'rename_sftp_files',
            'transfer_sftp_files',
          ])
            name: (args, cancelled) async {
              checkWorkspace(cancelled);
              final state = key.currentState;
              if (state == null || _aiSftpKey != key) {
                throw StateError('SFTP unavailable.');
              }
              return state._assistantFileAction(name, args, cancelled);
            },
      'search_workspace': bind(_aiSearch),
      if (workspacePage)
        'open_terminal': bind((args) async {
          final target = args['target']!;
          if (target == 'local') {
            _openLocalTerminalTab();
          } else {
            final host = _hosts
                .where((h) => h.id.toString() == target)
                .firstOrNull;
            if (host == null) throw StateError('Host unavailable.');
            await _connectHost(host);
          }
          return {'requested': target, 'attached': false};
        }),
      'open_workspace_editor': (args, cancelled) async {
        checkWorkspace(cancelled);
        return _aiOpenEditor(
          args,
          conversation,
          () => checkWorkspace(cancelled, opened: true),
        );
      },
      'manage_workspace_record': (args, cancelled) async {
        checkWorkspace(cancelled);
        return _aiManageRecord(
          args,
          conversation,
          () => checkWorkspace(cancelled, opened: true),
        );
      },
      if (workspacePage)
        'read_workspace_draft': bind((_) {
          final (kind, fields) = _aiActiveDrawer();
          return {'resource': kind, ...fields.inspect(conversation)};
        }),
      if (workspacePage)
        'update_workspace_draft': bind((args) {
          final (_, fields) = _aiActiveDrawer();
          return _aiUpdate(fields, conversation, args);
        }),
    };
  }

  Map<String, Object?> _aiUpdate(
    _AiDrawerFields fields,
    AiConversationController conversation,
    Map<String, String> args,
  ) => fields.update(
    conversation,
    args,
    keys: _keyEntries,
    identities: _identityEntries,
    validReference: (key, id) => switch (key) {
      'key_id' => _keys.any((item) => item.id == id),
      'identity_id' => _identities.any((item) => item.id == id),
      'proxy_id' => _proxies.any((item) => item.id == id),
      'package_id' => _snippetPackages.any((item) => item.id == id),
      'host_id' => _hosts.any((item) => item.id == id),
      _ => false,
    },
  );

  (_SidebarSection, List<_WorkspaceItemData>) _aiResources(String resource) =>
      switch (resource) {
        'host' => (_SidebarSection.hosts, _hosts),
        'group' => (_SidebarSection.hosts, _groups),
        'proxy' => (_SidebarSection.proxies, _proxies),
        'port_forward' => (_SidebarSection.portForwarding, _portForwards),
        'snippet' => (_SidebarSection.snippets, _snippets),
        'snippet_package' => (_SidebarSection.snippets, _snippetPackages),
        'key' || 'certificate' => (
          _SidebarSection.keychain,
          _keys
              .where(
                (item) =>
                    (item.certificate?.isNotEmpty ?? false) ==
                    (resource == 'certificate'),
              )
              .toList(),
        ),
        'known_host' => (
          _SidebarSection.knownHosts,
          _parseKnownHosts(_knownHostsText),
        ),
        'identity' => (_SidebarSection.keychain, _identities),
        _ => throw StateError('Unsupported resource.'),
      };
  String _aiResourceId(_WorkspaceItemData item) => switch (item) {
    _HostItem(:final id) => id.toString(),
    _GroupItem(:final id) => id.toString(),
    _ProxyItem(:final id) => id.toString(),
    _PortForwardItem(:final id) => id.toString(),
    _SnippetItem(:final id) => id.toString(),
    _SnippetPackageItem(:final id) => id.toString(),
    // A line number alone can silently point to a different host after reload.
    _KnownHostItem() => const Uuid().v5(
      Namespace.url.value,
      '${item.lineIndex}:${item.line}',
    ),
    _KeyItem(:final id) => id.toString(),
    _IdentityItem(:final id) => id.toString(),
    _ => throw StateError('Unsupported resource.'),
  };

  Object _aiSearch(Map<String, String> args) {
    final query = (args['query'] ?? '').toLowerCase();
    if (args['resource'] == 'log') {
      final logs = _terminalLogs
          .where((log) => log.title.toLowerCase().contains(query))
          .take(51)
          .toList();
      return {
        'resource': 'log',
        'truncated': logs.length > 50 || _terminalLogsHasMore,
        'items': [
          for (final log in logs.take(50))
            {
              'id': log.id,
              'name': log.title,
              'started_at': log.startedAt.toString(),
            },
        ],
      };
    }
    final (_, items) = _aiResources(args['resource']!);
    // Never serialize a datastore model or a card subtitle. They can contain
    // credentials, commands, and full key material.
    final matches = items
        .where(
          (item) =>
              item.name.toLowerCase().contains(query) ||
              item is _HostItem &&
                  (item.host ?? '').toLowerCase().contains(query),
        )
        .take(51)
        .toList();
    return {
      'resource': args['resource'],
      'truncated': matches.length > 50,
      'items': [
        for (final item in matches.take(50))
          {
            'id': _aiResourceId(item),
            'name': item.name,
            if (item is _HostItem) ...{
              'type': item.type,
              'address': item.host,
              'port': item.port,
            },
          },
      ],
    };
  }

  void _aiShowSection(_SidebarSection section) {
    if (_tab != _WorkspaceTab.vaults) _selectWorkspaceTab(_WorkspaceTab.vaults);
    _setWorkspaceState(() {
      _editorRequest = null;
      _section = section;
    });
  }

  Future<Object> _aiManageRecord(
    Map<String, String> args,
    AiConversationController chat,
    VoidCallback check,
  ) async {
    final id = args['resource_id']!;
    final action = args['action']!;
    if (args['resource'] == 'known_host') {
      final item = _parseKnownHosts(_knownHostsText)
          .where((e) => _aiResourceId(e) == id)
          .firstOrNull;
      if (item == null || action == 'replay') {
        throw StateError('Known host unavailable.');
      }
      if (action == 'create_host') {
        if (!item.canConvertToHost) throw StateError('No usable host address.');
        return _aiOpenEditor(
          {
            'resource': 'host',
            'resource_id': 'new',
            'address': item.host!,
            'port': '${item.port ?? 22}',
            'name': item.host!,
          },
          chat,
          check,
        );
      }
      _aiShowSection(_SidebarSection.knownHosts);
      _itemSelectionControllers[_section]!.select(
        identity: _workspaceItemIdentity(item),
        selectionScopeId: _KnownHostItem,
      );
      if (action == 'request_delete') unawaited(_deleteKnownHost(item));
    } else {
      final log = _terminalLogs.where((e) => e.id == id).firstOrNull;
      if (log == null || action == 'create_host') {
        throw StateError('Log unavailable.');
      }
      _aiShowSection(_SidebarSection.logs);
      _selectTerminalLog(log);
      switch (action) {
        case 'details':
          unawaited(
            showNautermDialog<void>(
              context: context,
              builder: (_) =>
                  _LogDetailsDialog(log: log, dataStore: _dataStore),
            ),
          );
        case 'replay':
          _replayTerminalLog(log);
        case 'request_delete':
          unawaited(_deleteTerminalLog(log));
      }
    }
    return {'requested': action, 'id': id};
  }

  Future<Object> _aiOpenEditor(
    Map<String, String> args,
    AiConversationController chat,
    VoidCallback check,
  ) async {
    final resource = args['resource']!;
    final (section, items) = _aiResources(resource);
    final name = args['resource_name']?.trim().toLowerCase();
    final id = args['resource_id'];
    final candidates = items
        .where(
          (item) => name == null
              ? _aiResourceId(item) == id
              : item.name.trim().toLowerCase() == name,
        )
        .take(2)
        .toList();
    if (candidates.length > 1) {
      throw StateError('Multiple matches. Choose a resource ID.');
    }
    final item = candidates.firstOrNull;
    if (id != 'new' && item == null) throw StateError('Resource unavailable.');
    _aiShowSection(section);
    if (item != null) {
      _editSelectedWorkspaceItem(item);
    } else {
      switch (resource) {
        case 'host':
          _createHost();
        case 'group':
          _createGroup();
        case 'key':
          _createKey();
        case 'certificate':
          _createCertificate();
        case 'identity':
          _createIdentity();
        case 'proxy':
          _createProxy();
        case 'port_forward':
          _createPortForward();
        case 'snippet':
          await _createSnippet();
        case 'snippet_package':
          _createSnippetPackage();
        default:
          throw StateError('Unsupported editor.');
      }
    }
    final entry = _editorStack.lastOrNull;
    if (entry == null) throw StateError('Editor unavailable.');
    final patch = Map.of(args)
      ..remove('resource')
      ..remove('resource_id')
      ..remove('resource_name')
      ..remove('explanation');
    final result = {
      'requested': resource,
      'id': item == null ? 'new' : _aiResourceId(item),
      'saved': false,
    };
    if (patch.isEmpty) return result;

    // Wait for this particular drawer, including asynchronous host details.
    if (entry.request case _LoadHostEditorRequest loader) {
      if (await loader.load() == null) throw StateError('Host unavailable.');
    }
    await WidgetsBinding.instance.endOfFrame;
    check();
    if (_section != section || !identical(entry, _editorStack.lastOrNull)) {
      throw StateError('ai.error.changedDraft');
    }
    final (kind, fields) = _aiActiveDrawer();
    if (kind != resource ||
        entry.draft.children.values.any((draft) => draft.hasChanges) ||
        entry.draft.hasChanges ||
        entry.draft.readHasChanges?.call() != false) {
      throw StateError('ai.error.changedDraft');
    }
    final token = fields.inspect(chat)['draft_token'] as String;
    return {
      ...result,
      ..._aiUpdate(fields, chat, {...patch, 'draft_token': token}),
    };
  }

  (String, _AiDrawerFields) _aiActiveDrawer() {
    final kind = switch (_editorRequest) {
      _HostEditorRequest() || _LoadHostEditorRequest() => 'host',
      _GroupEditorRequest() => 'group',
      _ProxyEditorRequest() => 'proxy',
      _KeyEditorRequest(:final certificateMode, :final initial) =>
        certificateMode || (initial?.certificate?.isNotEmpty ?? false)
            ? 'certificate'
            : 'key',
      _IdentityEditorRequest() => 'identity',
      _PortForwardEditorRequest() => 'port_forward',
      _SnippetEditorRequest() => 'snippet',
      _SnippetPackageEditorRequest() => 'snippet_package',
      _ => null,
    };
    final fields = _editorStack.lastOrNull?.draft.assistant;
    if (_tab != _WorkspaceTab.vaults || kind == null || fields == null) {
      throw StateError(
        'Open a supported editor first and wait for it to load.',
      );
    }
    return (kind, fields);
  }
}

/// An inspection authorizes no writes. Each approved patch must refer to
/// that same mounted form, chat and snapshot. Undo preserves later user edits.
class _AiDrawerFields {
  _AiDrawerFields(this.fields, this.apply, this.notify);
  final Map<String, _WorkspaceDraftField> fields;
  final void Function(Map<String, Object?> patch) apply;
  final VoidCallback notify;
  static const names = {
    'name': 'name',
    'address': 'host',
    'username': 'username',
    'port': 'port',
    'ssh_enabled': 'sshEnabled',
    'telnet_enabled': 'telnetEnabled',
    'telnet_port': 'telnetPort',
    'telnet_username': 'telnetUsername',
    'shell': 'shell',
    'work_dir': 'workDir',
    'serial_port': 'serial.portController',
    'baud_rate': 'serial.baudController',
    'parity': 'serial.parity',
    'data_bits': 'serial.dataBits',
    'stop_bits': 'serial.stopBits',
    'flow_control': 'serial.flowControl',
    'description': 'description',
    'script': 'script',
    'bind_address': 'bindAddress',
    'bind_port': 'bindPort',
    'destination_host': 'destinationHost',
    'destination_port': 'destinationPort',
    'host_id': 'hostId',
    'package_id': 'packageId',
    'proxy_id': 'proxyId',
    'key_id': 'keyId',
    'identity_id': 'identityId',
  };
  Map<String, String> get mapping => {
    for (final pair in names.entries)
      if (fields.containsKey(pair.value)) pair.key: pair.value,
    if (fields['type']?.read() is NautermHostType) 'type': 'type',
    if (fields['type']?.read() is String)
      (fields.containsKey('bindPort') ? 'forward_type' : 'proxy_type'): 'type',
  };
  String? token;
  WeakReference<AiConversationController>? owner;
  Map<String, String?>? snapshot;
  final before = <String, Object?>{};
  final after = <String, Object?>{};
  Iterable<String> get changes => mapping.entries
      .where((e) => after.containsKey(e.value))
      .map((e) => e.key);
  Map<String, String?> _values() => {
    for (final pair in mapping.entries)
      pair.key: switch (fields[pair.value]!.read()) {
        TextEditingValue(:final text) => text,
        SerialFlowControl value => value.storageValue,
        Enum value => value.name,
        final value => value?.toString(),
      },
  };
  Map<String, Object?> inspect(AiConversationController chat) {
    owner = WeakReference(chat);
    token = const Uuid().v4();
    snapshot = _values();
    return {'draft_token': token, 'fields': snapshot};
  }

  Map<String, Object?> update(
    AiConversationController chat,
    Map<String, String> args, {
    required List<KeyEntry> keys,
    required List<IdentityEntry> identities,
    required bool Function(String, int) validReference,
  }) {
    if (owner?.target != chat ||
        token == null ||
        args['draft_token'] != token ||
        !mapEquals(snapshot, _values())) {
      throw StateError('ai.error.changedDraft');
    }
    final patch = <String, Object?>{};
    final fieldKeys = mapping;
    for (final pair in args.entries) {
      if (pair.key == 'explanation' || pair.key == 'draft_token') continue;
      final key = fieldKeys[pair.key];
      final value = pair.value;
      if (key == null ||
          (pair.key != 'script' && value.contains(RegExp(r'[\r\n\t]')))) {
        throw StateError('Invalid draft field.');
      }
      if (const {
        'port',
        'telnet_port',
        'bind_port',
        'destination_port',
        'baud_rate',
      }.contains(pair.key)) {
        final number = int.tryParse(value);
        if (number == null ||
            number < 1 ||
            number > (pair.key == 'baud_rate' ? 0xffffffff : 65535)) {
          throw StateError('Invalid port or baud rate.');
        }
      }
      if (pair.key.endsWith('_id') &&
          !validReference(pair.key, int.tryParse(value) ?? -1)) {
        throw StateError('Resource unavailable.');
      }
      patch[key] = switch (pair.key) {
        'type' => NautermHostType.values.byName(value),
        'forward_type' || 'proxy_type' => value,
        'flow_control' => SerialFlowControl.fromStorage(value),
        'parity' => SerialParity.values.byName(value),
        'data_bits' ||
        'stop_bits' ||
        'key_id' ||
        'identity_id' ||
        'proxy_id' ||
        'package_id' ||
        'host_id' => int.parse(value),
        'ssh_enabled' || 'telnet_enabled' => bool.parse(value),
        _ => TextEditingValue(
          text: value,
          selection: TextSelection.collapsed(offset: value.length),
        ),
      };
    }
    if (patch.isEmpty ||
        (patch.containsKey('keyId') && patch.containsKey('identityId'))) {
      throw StateError('Invalid draft changes.');
    }
    if (patch.containsKey('keyId')) {
      if (fields.containsKey('identityId')) {
        if (fields['identityId']!.read() != null &&
            !patch.containsKey('username')) {
          patch['username'] = TextEditingValue.empty;
        }
        patch['identityId'] = null;
      }
      for (final field in const ['sshCredentialKind', 'credentialKind']) {
        if (!fields.containsKey(field)) continue;
        patch[field] = _credentialKindForKeyId(keys, patch['keyId'] as int);
      }
    }
    if (patch.containsKey('identityId')) {
      if (patch.containsKey('username')) {
        throw StateError('Use either an identity or a username.');
      }
      if (fields.containsKey('keyId')) patch['keyId'] = null;
      if (fields.containsKey('sshCredentialKind')) {
        patch['sshCredentialKind'] = null;
      }
      if (fields.containsKey('username')) {
        final identity = _identityById(identities, patch['identityId'] as int)!;
        patch['username'] = TextEditingValue(text: identity.name);
      }
    }
    for (final entry in const {
      'port': 'portConfigured',
      'sshEnabled': 'sshConfigured',
      'telnetEnabled': 'telnetConfigured',
      'telnetPort': 'telnetPortConfigured',
    }.entries) {
      if (fields.containsKey(entry.value) && patch.containsKey(entry.key)) {
        patch[entry.value] = true;
      }
    }
    if (patch.containsKey('name') && fields.containsKey('nameIsAutomatic')) {
      patch['nameIsAutomatic'] = false;
    }
    token = null;
    final previous = {for (final key in patch.keys) key: fields[key]!.read()};
    apply(patch);
    before
      ..clear()
      ..addAll(previous);
    after
      ..clear()
      ..addAll({for (final key in patch.keys) key: fields[key]!.read()});
    notify();
    return {'changed': changes.toList(), 'saved': false};
  }

  void undo() {
    bool unchanged(String key) =>
        _editorDraftValuesEqual(fields[key]!.read(), after[key]);
    apply({
      for (final key in before.keys)
        if (unchanged(key) && (key != 'nameIsAutomatic' || unchanged('name')))
          key: before[key],
    });
    before.clear();
    after.clear();
    token = null;
    notify();
  }
}
