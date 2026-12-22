use serde_json::Value;

fn fixture() -> Value {
    let bytes = include_bytes!("fixtures/native-console-protocol.json");
    serde_json::from_slice(bytes).expect("valid native console protocol fixture")
}

fn bytes(hex: &str) -> Vec<u8> {
    let text: String = hex.chars().filter(|c| !c.is_whitespace()).collect();
    assert_eq!(text.len() % 2, 0, "hex has an even number of digits");
    (0..text.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&text[i..i + 2], 16).expect("hex byte"))
        .collect()
}

fn decode_u16(packet: &[u8], offset: usize) -> usize {
    usize::from(u16::from_le_bytes(
        packet[offset..offset + 2].try_into().unwrap(),
    ))
}

fn decode_u32(packet: &[u8], offset: usize) -> u32 {
    u32::from_le_bytes(packet[offset..offset + 4].try_into().unwrap())
}

fn decode_u64(packet: &[u8], offset: usize) -> u64 {
    u64::from_le_bytes(packet[offset..offset + 8].try_into().unwrap())
}

#[test]
fn h264_stream_zero_packets_pin_header_and_extended_payload_offset() {
    let f = fixture();
    assert_eq!(f["fixtureVersion"], 1);
    assert_eq!(f["codecs"]["h264"], 0);
    assert_eq!(f["minimumMediaHeaderBytes"], 24);
    let packets = f["videoPackets"].as_array().unwrap();
    assert_eq!(packets.len(), 2);
    for (index, expected) in packets.iter().enumerate() {
        assert_eq!(expected["stream"], 0);
        assert_eq!(expected["codec"], "h264");
        assert_eq!(expected["expectedAck"], true);
        let packet = bytes(expected["hex"].as_str().unwrap());
        let header_len = usize::from(packet[3]);
        assert!(header_len >= 24);
        assert!(header_len <= packet.len());
        assert_eq!(packet[0], 1);
        assert_eq!(packet[2], 0);
        assert_eq!(packet[12], 0);
        assert_eq!(decode_u32(&packet, 4), 0xffff_ffff - index as u32);
        assert_eq!(decode_u16(&packet, 8), 1920);
        assert_eq!(decode_u16(&packet, 10), 1080);
        assert_eq!(decode_u64(&packet, 16), 1_000_000 + index as u64);
        assert_eq!(packet[header_len..], vec![0xde, 0xad, 0xbe, 0xef]);
        assert_eq!(
            usize::from(packet[3]),
            expected["headerBytes"].as_u64().unwrap() as usize
        );
    }
}

#[test]
fn malformed_header_lengths_are_rejected() {
    let f = fixture();
    for case in f["malformedHeaderLengths"].as_array().unwrap() {
        let packet = bytes(case["hex"].as_str().unwrap());
        let valid = packet.len() >= 24 && (24..=packet.len()).contains(&usize::from(packet[3]));
        assert!(!valid, "{}", case["description"]);
    }
}

#[test]
fn valid_unknown_codec_is_still_acknowledged_without_decoding() {
    let f = fixture();
    let expected = f["unknownCodec"].as_object().unwrap();
    assert_eq!(expected["codec"], 255);
    assert_eq!(expected["expectedVideoHeader"], Value::Null);
    assert_eq!(expected["expectedAck"], true);
    let packet = bytes(expected["hex"].as_str().unwrap());
    assert_eq!(packet[0], 1);
    assert_eq!(packet[2], 255);
    assert!(packet.len() >= 24 && (24..=packet.len()).contains(&usize::from(packet[3])));
    assert_eq!(decode_u32(&packet, 4), 9);
    assert_eq!(packet[12], 0);
    assert_eq!(packet[24..], vec![0xde, 0xad, 0xbe, 0xef]);
}

#[test]
fn video_before_session_id_waits_then_flushes_latest_ack() {
    let f = fixture();
    let pre_sid = &f["preSidVideo"];
    assert_eq!(pre_sid["channel"], 7);
    assert_eq!(pre_sid["stream"], 0);
    assert_eq!(pre_sid["beforeSessionId"], "recordLatestOnly");
    assert_eq!(pre_sid["afterSessionId"], "flushLatest");
    assert_eq!(pre_sid["sessionId"], 0x1234_5678);
    let packet = bytes(pre_sid["hex"].as_str().unwrap());
    assert_eq!(packet[0], 1);
    assert_eq!(decode_u32(&packet, 4), 42);
    assert_eq!(packet[12], 0);
    assert_eq!(packet[24..], vec![0xde, 0xad, 0xbe, 0xef]);
}

#[test]
fn ack_bytes_are_little_endian_with_explicit_stream_zero() {
    let f = fixture();
    let ack = &f["ack"];
    assert_eq!(ack["kind"], 1);
    assert_eq!(ack["sid"], 0x1234_5678);
    assert_eq!(ack["sequence"], 0xffff_ffffu64);
    assert_eq!(ack["stream"], 0);
    let packet = bytes(ack["hex"].as_str().unwrap());
    assert_eq!(packet.len(), 10);
    assert_eq!(packet[0], 1);
    assert_eq!(decode_u32(&packet, 1), 0x1234_5678);
    assert_eq!(decode_u32(&packet, 5), 0xffff_ffff);
    assert_eq!(packet[9], 0);
}

#[test]
fn native_session_has_h264_settings_and_no_audio() {
    let f = fixture();
    assert_eq!(f["connect"]["audio"], false);
    assert_eq!(f["connect"]["settings"]["codec"], "h264");
    assert_eq!(f["keyframeIntervalMilliseconds"], 500);
}
