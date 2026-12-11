pub(crate) const KIBIBYTE: u64 = 1024;
pub(crate) const MEBIBYTE: u64 = KIBIBYTE * KIBIBYTE;
pub(crate) const GIBIBYTE: u64 = MEBIBYTE * KIBIBYTE;

/// Formats a byte count in IEC binary units, with at most one decimal place.
pub(crate) fn format_byte_size(bytes: u64) -> String {
    if bytes < KIBIBYTE {
        return format!("{bytes} B");
    }

    const UNITS: [&str; 6] = ["KiB", "MiB", "GiB", "TiB", "PiB", "EiB"];
    let mut value = bytes as f64 / KIBIBYTE as f64;
    let mut unit = 0;
    while value >= KIBIBYTE as f64 && unit < UNITS.len() - 1 {
        value /= KIBIBYTE as f64;
        unit += 1;
    }

    let tenths = (value * 10.).round() as u64;
    if tenths == KIBIBYTE * 10 && unit < UNITS.len() - 1 {
        return format!("1 {}", UNITS[unit + 1]);
    }
    let whole = tenths / 10;
    let fraction = tenths % 10;
    if fraction == 0 {
        format!("{whole} {}", UNITS[unit])
    } else {
        format!("{whole}.{fraction} {}", UNITS[unit])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn formats_iec_units_with_at_most_one_decimal() {
        for (bytes, expected) in [
            (0, "0 B"),
            (1023, "1023 B"),
            (1024, "1 KiB"),
            (1280, "1.3 KiB"),
            (1536, "1.5 KiB"),
            (MEBIBYTE - 1, "1 MiB"),
            (MEBIBYTE, "1 MiB"),
            (GIBIBYTE, "1 GiB"),
            (GIBIBYTE * KIBIBYTE, "1 TiB"),
        ] {
            assert_eq!(format_byte_size(bytes), expected);
        }
    }
}
