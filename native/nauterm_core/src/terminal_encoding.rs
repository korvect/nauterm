use encoding_rs::{Decoder, Encoding, UTF_8};

pub(crate) fn encoding_from_label(label: &str) -> &'static Encoding {
    Encoding::for_label(label.trim().as_bytes()).unwrap_or(UTF_8)
}

pub(crate) fn decode_output(decoder: &mut Decoder, bytes: &[u8]) -> Vec<u8> {
    let Some(capacity) = decoder.max_utf8_buffer_length(bytes.len()) else {
        return bytes.to_vec();
    };
    let mut output = String::with_capacity(capacity);
    let _ = decoder.decode_to_string(bytes, &mut output, false);
    output.into_bytes()
}

pub(crate) fn encode_input(bytes: &[u8], encoding: &'static Encoding) -> Vec<u8> {
    if encoding == UTF_8 {
        return bytes.to_vec();
    }
    let text = String::from_utf8_lossy(bytes);
    let (encoded, _, _) = encoding.encode(&text);
    encoded.into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encodes_input_and_decodes_split_serial_output() {
        let encoding = encoding_from_label("GBK");
        assert_eq!(encode_input("中".as_bytes(), encoding), [0xd6, 0xd0]);
        let mut decoder = encoding.new_decoder_without_bom_handling();
        assert!(decode_output(&mut decoder, &[0xd6]).is_empty());
        assert_eq!(decode_output(&mut decoder, &[0xd0]), "中".as_bytes());
        assert_eq!(encode_input(&[0xff, b'\r'], UTF_8), [0xff, b'\r']);
    }
}
