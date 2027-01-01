import 'package:flutter_test/flutter_test.dart';
import 'package:nauterm/data/ssh_private_key.dart';
import 'package:nauterm/terminal/terminal_ffi.dart';

void main() {
  test(
    'Flutter generates a passphrase-protected mldsa44-ed25519 key in core',
    () async {
      final generated = await generateNativeSshKey(
        kind: 'mldsa44-ed25519',
        name: 'Hybrid key',
        passphrase: 'temporary passphrase',
        cipher: 'aes256-ctr',
        rounds: 16,
      );
      expect(generated.publicKey, startsWith('ssh-mldsa44-ed25519 '));
      expect(sshPrivateKeyRequiresPassphrase(generated.privateKey), isTrue);
    },
  );
  test(
    'Flutter generates a passphrase-protected mldsa87-p384 key in core',
    () async {
      final generated = await generateNativeSshKey(
        kind: 'mldsa87-p384',
        name: 'Hybrid P-384 key',
        passphrase: 'temporary passphrase',
        cipher: 'aes256-ctr',
        rounds: 16,
      );
      expect(generated.publicKey, startsWith('ssh-mldsa87-p384 '));
      expect(sshPrivateKeyRequiresPassphrase(generated.privateKey), isTrue);
    },
  );
}
