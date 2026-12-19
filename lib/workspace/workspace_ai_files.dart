part of 'nauterm_workspace.dart';

extension _WorkspaceAiFiles on _NautermWorkspaceState {
  GlobalObjectKey<_SftpPaneState>? get _aiSftpKey {
    if (_tab == _WorkspaceTab.sftp) return GlobalObjectKey(this);
    final tab = _selectedTerminalTab;
    if (_tab == _WorkspaceTab.sessions &&
        tab != null &&
        !_workspaceOverviewActive &&
        _terminalTabSftpActive(tab)) {
      return GlobalObjectKey(tab);
    }
    return null;
  }
}

typedef _AiFilePane = ({
  String scope,
  _SftpPaneLocation location,
  _SftpRemoteAuth? auth,
  List<_SftpFileEntry> entries,
  Set<String> selected,
});

extension _AiFileOps on _SftpPaneState {
  _AiFilePane _inspectFiles(_SftpPaneSlot slot) {
    final endpoint = slot == _SftpPaneSlot.left
        ? _leftPaneEndpoint
        : _rightPaneEndpoint;
    final location = _sftpPaneLocation(slot, endpoint);
    if (!_sftpPaneLocationIsCurrent(location) ||
        widget.remoteOnly && slot == _SftpPaneSlot.left) {
      throw StateError('File pane unavailable.');
    }
    final local = _localSessionForSlot(slot);
    final remote = _remoteSessionForSlot(slot);
    final localFiles = endpoint == _SftpPaneEndpoint.local;
    final auth = localFiles ? null : remote.connection?.auth;
    if (localFiles
        ? local.loading ||
              local.loadError != null ||
              local.hasUnrepresentableNames
        : auth == null ||
              remote.loading ||
              remote.loadError != null ||
              remote.sudoSessionAuthenticated) {
      throw StateError('File pane unavailable.');
    }
    final target = auth == null
        ? 'local'
        : '${auth.username}@${auth.host}:${auth.port}';
    final revision = localFiles ? local.loadGeneration : remote.loadGeneration;
    final filter =
        (localFiles ? local.filterController : remote.filterController).text
            .toLowerCase();
    final entries = localFiles ? local.entries : remote.entries;
    final selection = localFiles
        ? _selectedEntries(local)
        : _selectedRemoteEntries(remote);
    return (
      scope:
          '$target · ${location.path} · ${identityHashCode(auth ?? local)}-$revision',
      location: location,
      auth: auth,
      entries: entries
          .where((e) => !e.isParent && e.name.toLowerCase().contains(filter))
          .toList(),
      selected: {
        for (final e in selection)
          if (!e.isDirectory && !e.isParent) e.name,
      },
    );
  }

  Future<Object> _assistantFileAction(
    String action,
    Map<String, String> args,
    bool Function() cancelled,
  ) async {
    final slot = _SftpPaneSlot.values.byName(args['pane']!);
    final source = _inspectFiles(slot);
    if (action == 'list_sftp_files') {
      final query = (args['query'] ?? '').toLowerCase();
      final matches = source.entries
          .where((e) => e.name.toLowerCase().contains(query))
          .take(101)
          .toList();
      return {
        'scope': source.scope,
        'truncated': matches.length > 100,
        'entries': [
          for (final e in matches.take(100))
            {
              'name': e.name,
              'size': e.size,
              'directory': e.isDirectory,
              'selected': source.selected.contains(e.name),
            },
        ],
      };
    }
    if (source.scope != args['scope']) throw StateError('File pane changed.');
    final names = args['names']?.split('\n') ?? [args['name']!];
    final targets = args['new_names']?.split('\n');
    final create = action == 'write_sftp_text' && args['before'] == null;
    if (names.length > 32 ||
        names.toSet().length != names.length ||
        (!create && !names.every(source.selected.contains)) ||
        (targets != null &&
            (targets.length != names.length ||
                targets.toSet().length != names.length))) {
      throw StateError('Invalid file selection.');
    }
    final dest = action == 'transfer_sftp_files'
        ? _inspectFiles(
            slot == _SftpPaneSlot.left
                ? _SftpPaneSlot.right
                : _SftpPaneSlot.left,
          )
        : null;
    if (dest != null &&
        (dest.scope != args['destination'] ||
            (dest.auth == null) == (source.auth == null))) {
      throw StateError('Invalid destination.');
    }
    final auth = source.auth ?? dest?.auth;
    final dir = dest?.auth != null ? dest!.location.path : source.location.path;
    final results = <Map<String, Object>>[];
    for (var i = 0; i < names.length; i++) {
      if (cancelled() ||
          !_sftpPaneLocationIsCurrent(source.location) ||
          dest != null && !_sftpPaneLocationIsCurrent(dest.location)) {
        break;
      }
      final name = names[i];
      final file = <String, Object?>{
        'name': name,
        'directory': dir,
        ...switch (action) {
          'read_sftp_text' => {'action': 'read'},
          'write_sftp_text' => {
            'action': 'write',
            'before': args['before'],
            'after': args['after'],
          },
          'rename_sftp_files' => {
            'action': 'rename',
            'new_name': targets![i],
            'folder': args['folder'],
          },
          'transfer_sftp_files' => {
            'action': source.auth == null ? 'upload' : 'download',
            'local_directory': source.auth == null
                ? source.location.path
                : dest!.location.path,
          },
          _ => throw StateError('Unknown operation.'),
        },
      };
      try {
        final text = auth == null
            ? await executeAssistantLocalFile(file)
            : await _executeRemoteFile(auth, file, cancelled);
        if (action == 'read_sftp_text') return {'name': name, 'text': text};
        results.add({'name': name, 'ok': true});
      } catch (_) {
        results.add({'name': name, 'ok': false});
      }
    }
    if (action != 'read_sftp_text') {
      for (final pane in [source, ?dest]) {
        if (!_sftpPaneLocationIsCurrent(pane.location)) continue;
        final slot = pane.location.slot;
        if (pane.auth case final auth?) {
          final remote = _remoteSessionForSlot(slot);
          if (identical(remote.connection?.auth, auth)) {
            unawaited(
              _loadRemotePath(
                remote,
                auth,
                pane.location.path,
                host: remote.connection!.host,
                recordHistory: false,
                clearForward: false,
              ),
            );
          }
        } else {
          unawaited(
            _loadLocalPath(
              _localSessionForSlot(slot),
              pane.location.path,
              recordHistory: false,
              clearForward: false,
            ),
          );
        }
      }
    }
    return {
      'ok':
          results.length == names.length &&
          results.every((r) => r['ok'] == true),
      'results': results,
    };
  }

  Future<String?> _executeRemoteFile(
    _SftpRemoteAuth auth,
    Map<String, Object?> file,
    bool Function() cancelled,
  ) async {
    final id = _allocateSftpNativeTaskId();
    final timer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (cancelled() || !mounted) FfiSftpTaskExecutor.cancel(id);
    });
    try {
      final result = await _runAiFileWorker({
        ...auth.toArguments(file['directory'] as String),
        'taskId': id,
        'operation': {'op': 'assistant_file', 'file': file},
      });
      if (!result.ok) throw StateError('File operation failed.');
      return result.text;
    } finally {
      timer.cancel();
    }
  }
}

// Keep the isolate closure independent of widget state and cancellation handles.
Future<FfiSftpTaskResult> _runAiFileWorker(Map<String, Object?> arguments) =>
    Isolate.run(() => _runSftpTask(arguments, onProgress: (_) {}));
