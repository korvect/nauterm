use encoding_rs::Encoding;

use super::protocol::IAC;
use crate::terminal_encoding::encode_input;

pub(super) fn encode_client_input(bytes: &[u8], encoding: &'static Encoding) -> Vec<u8> {
    let mut encoded = encode_input(bytes, encoding);
    encoded = normalize_telnet_newlines(&encoded);
    escape_iac_bytes(&encoded)
}

pub(super) fn encode_client_input_binary(bytes: &[u8], encoding: &'static Encoding) -> Vec<u8> {
    let encoded = encode_input(bytes, encoding);
    escape_iac_bytes(&encoded)
}

fn normalize_telnet_newlines(bytes: &[u8]) -> Vec<u8> {
    let mut output = Vec::with_capacity(bytes.len());
    let mut index = 0;
    while index < bytes.len() {
        match bytes[index] {
            b'\r' => {
                output.extend_from_slice(b"\r\n");
                if bytes.get(index + 1) == Some(&b'\n') {
                    index += 1;
                }
            }
            b'\n' => output.extend_from_slice(b"\r\n"),
            byte => output.push(byte),
        }
        index += 1;
    }
    output
}

fn escape_iac_bytes(bytes: &[u8]) -> Vec<u8> {
    let mut output = Vec::with_capacity(bytes.len());
    for byte in bytes {
        output.push(*byte);
        if *byte == IAC {
            output.push(IAC);
        }
    }
    output
}

#[cfg(test)]
mod tests {
    use encoding_rs::UTF_8;

    use super::*;

    #[test]
    fn encodes_telnet_input_and_escapes_iac() {
        assert_eq!(
            encode_client_input(&[b'a', IAC, b'\r'], UTF_8),
            [b'a', IAC, IAC, b'\r', b'\n']
        );
        assert_eq!(
            encode_client_input(b"one\r\ntwo\n", UTF_8),
            b"one\r\ntwo\r\n"
        );
    }
}
