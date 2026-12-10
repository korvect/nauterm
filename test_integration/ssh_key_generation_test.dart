import 'package:flutter_test/flutter_test.dart';
import 'package:nauterm/data/ssh_private_key.dart';
import 'package:nauterm/terminal/terminal_ffi.dart';

void main() {
  test(
    'Flutter generates a passphrase-protected ML-DSA-44 + ED25519 key in core',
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
}
